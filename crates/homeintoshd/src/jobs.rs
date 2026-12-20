//! Background jobs: install, uninstall, refresh.

use crate::state::{now, AppState, Job};
use homeintosh_core::install::{self, Progress};
use homeintosh_core::Recipe;
use std::sync::{Arc, Mutex};

pub fn spawn_install(
    state: &Arc<AppState>,
    recipe: Recipe,
    variant: Option<String>,
    action: &str,
) -> Job {
    let job = Arc::new(Mutex::new(Job::new(action, &recipe, variant.clone())));
    let snapshot = job.lock().map(|j| j.clone()).unwrap_or_else(|_| {
        Job::new(action, &recipe, variant.clone())
    });
    let initial = snapshot.clone();
    let state_bg = state.clone();
    let job_bg = job.clone();
    tokio::spawn(async move {
        {
            let mut jobs = state_bg.jobs.write().await;
            jobs.push(job_bg.clone());
            while jobs.len() > 80 {
                jobs.remove(0);
            }
        }
        state_bg.broadcast(&initial);

        let _guard = state_bg.install_lock.lock().await;
        update(&state_bg, &job_bg, |job| {
            job.status = "running".into();
            job.stage = "starting".into();
        });

        let progress_state = state_bg.clone();
        let progress_job = job_bg.clone();
        let progress: homeintosh_core::ProgressFn = Arc::new(move |event| {
            let mut guard = match progress_job.lock() {
                Ok(guard) => guard,
                Err(_) => return,
            };
            match event {
                Progress::Stage(stage) => {
                    guard.stage = stage.clone();
                    if guard.progress < 0.05 {
                        guard.progress = 0.05;
                    }
                }
                Progress::Download { downloaded, total } => {
                    guard.stage = "downloading".into();
                    if let Some(total) = total.filter(|t| *t > 0) {
                        guard.progress = (downloaded as f64 / total as f64).clamp(0.05, 0.95);
                    }
                }
                Progress::Log(line) => {
                    guard.push_log(line);
                }
            }
            let snapshot = guard.clone();
            drop(guard);
            progress_state.broadcast(&snapshot);
        });

        let result = install::install(
            &state_bg.home,
            &recipe,
            variant.as_deref(),
            progress,
        )
        .await;

        match result {
            Ok(record) => {
                update(&state_bg, &job_bg, |job| {
                    job.status = "done".into();
                    job.progress = 1.0;
                    job.stage = "installed".into();
                    job.message = format!(
                        "{} {} installed in {}",
                        record.id,
                        record.version,
                        record.path.display()
                    );
                    job.finished_at = Some(now());
                });
            }
            Err(err) => {
                let message = format!("{err:#}");
                update(&state_bg, &job_bg, |job| {
                    job.status = "failed".into();
                    job.stage = "failed".into();
                    job.push_log(message.clone());
                    job.message = message;
                    job.finished_at = Some(now());
                });
            }
        }
        state_bg.reload_recipes().await;
    });
    snapshot
}

pub fn spawn_uninstall(state: &Arc<AppState>, id: &str, name: &str) -> Job {
    let recipe = Recipe {
        id: id.to_string(),
        name: name.to_string(),
        version: String::new(),
        forge: None,
        creator: String::new(),
        description: String::new(),
        homepage: None,
        license: None,
        tags: Vec::new(),
        icon: None,
        bin: None,
        git: None,
        app: None,
        readme: String::new(),
        postinstall: Vec::new(),
        source: None,
        raw: String::new(),
    };
    let job = Arc::new(Mutex::new(Job::new("uninstall", &recipe, None)));
    let snapshot = job.lock().map(|j| j.clone()).unwrap();
    let state_bg = state.clone();
    let job_bg = job.clone();
    let id_owned = id.to_string();
    tokio::spawn(async move {
        {
            let mut jobs = state_bg.jobs.write().await;
            jobs.push(job_bg.clone());
        }
        update(&state_bg, &job_bg, |job| {
            job.status = "running".into();
            job.stage = "removing".into();
            job.progress = 0.3;
        });
        let home = state_bg.home.clone();
        let id = id_owned;
        let result = tokio::task::spawn_blocking(move || install::uninstall(&home, &id)).await;
        match result {
            Ok(Ok(record)) => update(&state_bg, &job_bg, |job| {
                job.status = "done".into();
                job.progress = 1.0;
                job.stage = "removed".into();
                job.message = format!("{} removed", record.id);
                job.finished_at = Some(now());
            }),
            Ok(Err(err)) => {
                let message = format!("{err:#}");
                update(&state_bg, &job_bg, |job| {
                    job.status = "failed".into();
                    job.stage = "failed".into();
                    job.message = message.clone();
                    job.push_log(message);
                    job.finished_at = Some(now());
                });
            }
            Err(err) => update(&state_bg, &job_bg, |job| {
                job.status = "failed".into();
                job.stage = "failed".into();
                job.message = err.to_string();
                job.finished_at = Some(now());
            }),
        }
        state_bg.reload_recipes().await;
    });
    snapshot
}

pub fn spawn_refresh(state: &Arc<AppState>) -> Job {
    let recipe = Recipe {
        id: "_refresh".into(),
        name: "Repositories".into(),
        version: String::new(),
        forge: None,
        creator: String::new(),
        description: String::new(),
        homepage: None,
        license: None,
        tags: Vec::new(),
        icon: None,
        bin: None,
        git: None,
        app: None,
        readme: String::new(),
        postinstall: Vec::new(),
        source: None,
        raw: String::new(),
    };
    let job = Arc::new(Mutex::new(Job::new("refresh", &recipe, None)));
    let snapshot = job.lock().map(|j| j.clone()).unwrap();
    let state_bg = state.clone();
    let job_bg = job.clone();
    tokio::spawn(async move {
        {
            let mut jobs = state_bg.jobs.write().await;
            jobs.push(job_bg.clone());
        }
        update(&state_bg, &job_bg, |job| {
            job.status = "running".into();
            job.stage = "syncing repositories".into();
            job.progress = 0.2;
        });
        let results = state_bg.home.sync_all().await;
        let mut lines = Vec::new();
        match results {
            Ok(results) => {
                for (name, result) in results {
                    match result {
                        Ok(count) => lines.push(format!("{name}: {count} recipes")),
                        Err(err) => lines.push(format!("{name}: failed ({err})")),
                    }
                }
            }
            Err(err) => lines.push(format!("sync failed: {err}")),
        }
        update(&state_bg, &job_bg, |job| {
            for line in &lines {
                job.push_log(line.clone());
            }
            job.status = "done".into();
            job.progress = 1.0;
            job.stage = "synced".into();
            job.message = lines.join(" · ");
            job.finished_at = Some(now());
        });
        state_bg.reload_recipes().await;
    });
    snapshot
}

fn update(state: &Arc<AppState>, job: &Arc<Mutex<Job>>, apply: impl FnOnce(&mut Job)) {
    let mut guard = match job.lock() {
        Ok(guard) => guard,
        Err(_) => return,
    };
    apply(&mut guard);
    let snapshot = guard.clone();
    drop(guard);
    state.broadcast(&snapshot);
}
