use homeintosh_core::{Home, Recipe};
use serde::Serialize;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};
use tokio::sync::{broadcast, RwLock};

#[derive(Debug, Clone, Serialize)]
pub struct Job {
    pub id: String,
    pub recipe_id: String,
    pub recipe_name: String,
    pub action: String,
    pub variant: Option<String>,
    pub status: String,
    pub progress: f64,
    pub stage: String,
    pub message: String,
    pub log: Vec<String>,
    pub started_at: u64,
    pub finished_at: Option<u64>,
}

impl Job {
    pub fn new(action: &str, recipe: &Recipe, variant: Option<String>) -> Self {
        Self {
            id: uuid::Uuid::new_v4()
                .simple()
                .to_string()
                .chars()
                .take(12)
                .collect(),
            recipe_id: recipe.id.clone(),
            recipe_name: recipe.name.clone(),
            action: action.into(),
            variant,
            status: "queued".into(),
            progress: 0.0,
            stage: "queued".into(),
            message: String::new(),
            log: Vec::new(),
            started_at: now(),
            finished_at: None,
        }
    }

    pub fn push_log(&mut self, line: String) {
        if self.log.len() > 250 {
            self.log.remove(0);
        }
        self.log.push(line);
    }
}

pub struct AppState {
    pub home: Home,
    pub recipes: RwLock<Vec<Recipe>>,
    pub jobs: RwLock<Vec<Arc<Mutex<Job>>>>,
    pub events: broadcast::Sender<Job>,
    pub install_lock: tokio::sync::Mutex<()>,
    pub cloud_connected: AtomicBool,
    pub started_at: u64,
}

impl AppState {
    pub fn new(home: Home) -> Arc<Self> {
        let (events, _) = broadcast::channel(256);
        Arc::new(Self {
            home,
            recipes: RwLock::new(Vec::new()),
            jobs: RwLock::new(Vec::new()),
            events,
            install_lock: tokio::sync::Mutex::new(()),
            cloud_connected: AtomicBool::new(false),
            started_at: now(),
        })
    }

    pub async fn reload_recipes(&self) {
        match self.home.load_recipes() {
            Ok(recipes) => {
                tracing::info!("loaded {} recipes", recipes.len());
                *self.recipes.write().await = recipes;
            }
            Err(err) => tracing::warn!("could not load recipes: {err:#}"),
        }
    }

    pub async fn job_snapshots(&self) -> Vec<Job> {
        let jobs = self.jobs.read().await;
        jobs.iter()
            .rev()
            .filter_map(|job| job.lock().ok().map(|job| job.clone()))
            .collect()
    }

    pub async fn find_job(&self, id: &str) -> Option<Job> {
        let jobs = self.jobs.read().await;
        for job in jobs.iter() {
            if let Ok(guard) = job.lock() {
                if guard.id == id {
                    return Some(guard.clone());
                }
            }
        }
        None
    }

    pub fn broadcast(&self, job: &Job) {
        let _ = self.events.send(job.clone());
    }
}

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}
