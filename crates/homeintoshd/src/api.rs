//! Local HTTP and WebSocket API used by the macOS app, CLI and same-Mac web page.

use crate::jobs;
use crate::state::AppState;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{Path, State};
use axum::http::{HeaderMap, HeaderValue, Method, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{delete, get, post};
use axum::{Json, Router};
use homeintosh_core::recipe::parse_recipe;
use homeintosh_core::Recipe;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::atomic::Ordering;
use std::sync::Arc;
use tower_http::cors::{AllowOrigin, CorsLayer};

const WEB_ORIGINS: [&str; 3] = [
    "https://homeintosh.thecastledev.es",
    "http://localhost:4321",
    "http://127.0.0.1:4321",
];

pub struct ApiError(pub anyhow::Error);

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": format!("{:#}", self.0) })),
        )
            .into_response()
    }
}

impl From<anyhow::Error> for ApiError {
    fn from(error: anyhow::Error) -> Self {
        Self(error)
    }
}

#[derive(Deserialize)]
struct InstallRequest {
    id: String,
    #[serde(default)]
    variant: Option<String>,
    #[serde(default)]
    recipe: Option<String>,
}

#[derive(Deserialize)]
struct UninstallRequest {
    id: String,
    #[serde(default)]
    name: Option<String>,
}

#[derive(Deserialize)]
struct RepoRequest {
    #[serde(default)]
    name: Option<String>,
    url: String,
}

#[derive(Deserialize)]
struct ConnectRequest {
    url: String,
    #[serde(default)]
    token: String,
    #[serde(default)]
    name: Option<String>,
}

pub fn router(state: Arc<AppState>) -> Router {
    Router::new()
        .route("/api/health", get(health))
        .route("/api/events", get(events))
        .route("/api/status", get(status))
        .route("/api/docker", get(docker_status))
        .route("/api/recipes", get(recipes))
        .route("/api/installed", get(installed))
        .route("/api/jobs", get(list_jobs))
        .route("/api/jobs/{id}", get(get_job))
        .route("/api/refresh", post(refresh))
        .route("/api/install", post(install))
        .route("/api/uninstall", post(uninstall))
        .route("/api/update", post(update))
        .route("/api/repos", get(list_repos).post(add_repo))
        .route("/api/repos/{name}", delete(remove_repo))
        .route("/api/config", get(config))
        .route("/api/connect", post(connect))
        .layer(
            CorsLayer::new()
                .allow_origin(AllowOrigin::list([
                    HeaderValue::from_static(WEB_ORIGINS[0]),
                    HeaderValue::from_static(WEB_ORIGINS[1]),
                    HeaderValue::from_static(WEB_ORIGINS[2]),
                ]))
                .allow_methods([Method::GET, Method::POST, Method::DELETE])
                .allow_headers([axum::http::header::CONTENT_TYPE])
                .allow_private_network(true),
        )
        .with_state(state)
}

pub async fn serve(state: Arc<AppState>, port: u16) -> anyhow::Result<()> {
    let app = router(state);
    let listener = tokio::net::TcpListener::bind(("127.0.0.1", port)).await?;
    tracing::info!("api listening on http://127.0.0.1:{port}");
    axum::serve(listener, app).await?;
    Ok(())
}

async fn health() -> Json<Value> {
    Json(json!({ "ok": true, "service": "homeintosh", "version": homeintosh_core::VERSION }))
}

async fn events(
    headers: HeaderMap,
    State(state): State<Arc<AppState>>,
    ws: WebSocketUpgrade,
) -> Response {
    let origin = headers
        .get(axum::http::header::ORIGIN)
        .and_then(|value| value.to_str().ok());
    if origin.is_none_or(|value| !WEB_ORIGINS.contains(&value)) {
        return StatusCode::FORBIDDEN.into_response();
    }
    ws.on_upgrade(move |socket| stream_events(socket, state))
}

async fn stream_events(mut socket: WebSocket, state: Arc<AppState>) {
    let mut events = state.events.subscribe();
    loop {
        tokio::select! {
            message = socket.recv() => {
                match message {
                    Some(Ok(Message::Close(_))) | None | Some(Err(_)) => break,
                    _ => {}
                }
            }
            event = events.recv() => {
                let Ok(job) = event else { continue };
                let finished = job.status == "done" || job.status == "failed";
                if socket.send(Message::Text(json!({ "type": "job", "job": job }).to_string().into())).await.is_err() {
                    break;
                }
                if finished {
                    let installed = state.home.load_state().map(|saved| saved.installed.into_values().collect::<Vec<_>>()).unwrap_or_default();
                    if socket.send(Message::Text(json!({ "type": "installed", "installed": installed }).to_string().into())).await.is_err() {
                        break;
                    }
                }
            }
        }
    }
}

async fn status(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let recipes = state.recipes.read().await.len();
    let installed = state.home.load_state().map(|s| s.installed.len()).unwrap_or(0);
    let config = state.home.load_config().unwrap_or_default();
    let cloud = match &config.cloud {
        Some(cloud) => json!({
            "configured": true,
            "connected": state.cloud_connected.load(Ordering::Relaxed),
            "url": cloud.url,
            "name": cloud.agent_name,
        }),
        None => json!({ "configured": false, "connected": false }),
    };
    Ok(Json(json!({
        "ok": true,
        "version": homeintosh_core::VERSION,
        "root": state.home.root.display().to_string(),
        "started_at": state.started_at,
        "recipes": recipes,
        "installed": installed,
        "cloud": cloud,
        "bin": state.home.bin_dir(),
    })))
}

async fn docker_status() -> Json<Value> {
    let candidates = std::env::var_os("PATH")
        .into_iter()
        .flat_map(|path| std::env::split_paths(&path).map(|dir| dir.join("docker")).collect::<Vec<_>>())
        .chain([
            std::path::PathBuf::from("/usr/local/bin/docker"),
            std::path::PathBuf::from("/opt/homebrew/bin/docker"),
            std::path::PathBuf::from("/Applications/Docker.app/Contents/Resources/bin/docker"),
        ]);
    let binary = candidates.into_iter().find(|path| path.is_file());
    let Some(binary) = binary else {
        return Json(json!({ "installed": false, "configured": false }));
    };

    let configured = tokio::time::timeout(
        std::time::Duration::from_secs(3),
        tokio::process::Command::new(binary)
            .arg("info")
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .kill_on_drop(true)
            .status(),
    )
    .await
    .is_ok_and(|result| result.is_ok_and(|status| status.success()));
    Json(json!({ "installed": true, "configured": configured }))
}

async fn recipes(State(state): State<Arc<AppState>>) -> Json<Value> {
    let recipes = state.recipes.read().await.clone();
    let recipes = futures_util::future::join_all(recipes.into_iter().map(|mut recipe| async move {
        if let Err(error) = homeintosh_core::forge::resolve_version(&mut recipe).await {
            tracing::debug!("could not resolve latest release for {}: {error:#}", recipe.id);
        }
        recipe
    })).await;
    Json(json!({ "recipes": recipes }))
}

async fn installed(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let mut installed = state.home.load_state()?.installed.into_values().collect::<Vec<_>>();
    for record in &mut installed {
        if record.variant == "app" {
            if let Some(version) = installed_app_version(&record.path) {
                record.version = version;
            }
        }
    }
    let jobs = state.job_snapshots().await;
    let active: Vec<_> = jobs
        .into_iter()
        .filter(|job| job.status == "running" || job.status == "queued")
        .collect();
    Ok(Json(json!({
        "installed": installed,
        "active": active,
        "bin": state.home.bin_dir(),
    })))
}

fn installed_app_version(path: &std::path::Path) -> Option<String> {
    let plist = path.join("Contents/Info.plist");
    ["CFBundleShortVersionString", "CFBundleVersion"]
        .into_iter()
        .find_map(|key| {
            let output = std::process::Command::new("/usr/bin/plutil")
                .args(["-extract", key, "raw", "-o", "-"])
                .arg(&plist)
                .output()
                .ok()?;
            output
                .status
                .success()
                .then(|| String::from_utf8_lossy(&output.stdout).trim().to_string())
                .filter(|version| !version.is_empty())
        })
}

async fn list_jobs(State(state): State<Arc<AppState>>) -> Json<Value> {
    let jobs = state.job_snapshots().await;
    Json(json!({ "jobs": jobs }))
}

async fn get_job(
    State(state): State<Arc<AppState>>,
    Path(id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    match state.find_job(&id).await {
        Some(job) => Ok(Json(json!(job))),
        None => Err(ApiError(anyhow::anyhow!("job `{id}` not found"))),
    }
}

async fn refresh(State(state): State<Arc<AppState>>) -> Json<Value> {
    let job = jobs::spawn_refresh(&state);
    Json(json!(job))
}

async fn install(
    State(state): State<Arc<AppState>>,
    Json(request): Json<InstallRequest>,
) -> Result<Json<Value>, ApiError> {
    let (recipe, variant) = resolve_recipe(&state, &request).await?;
    let job = jobs::spawn_install(&state, recipe, variant, "install");
    Ok(Json(json!(job)))
}

async fn update(
    State(state): State<Arc<AppState>>,
    Json(request): Json<InstallRequest>,
) -> Result<Json<Value>, ApiError> {
    let (recipe, variant) = resolve_recipe(&state, &request).await?;
    let job = jobs::spawn_install(&state, recipe, variant, "update");
    Ok(Json(json!(job)))
}

async fn uninstall(
    State(state): State<Arc<AppState>>,
    Json(request): Json<UninstallRequest>,
) -> Result<Json<Value>, ApiError> {
    let name = request
        .name
        .or_else(|| {
            state
                .home
                .load_state()
                .ok()
                .and_then(|s| s.installed.get(&request.id).map(|r| r.id.clone()))
        })
        .unwrap_or_else(|| request.id.clone());
    let job = jobs::spawn_uninstall(&state, &request.id, &name);
    Ok(Json(json!(job)))
}

async fn resolve_recipe(
    state: &Arc<AppState>,
    request: &InstallRequest,
) -> Result<(Recipe, Option<String>), ApiError> {
    let recipe = if let Some(md) = request.recipe.as_deref().filter(|md| !md.trim().is_empty()) {
        parse_recipe(md)?
    } else {
        let cached = state
            .recipes
            .read()
            .await
            .iter()
            .find(|recipe| recipe.id == request.id)
            .cloned();
        match cached {
            Some(recipe) => recipe,
            None => {
                let _ = state.home.sync_all().await;
                state.reload_recipes().await;
                state
                    .recipes
                    .read()
                    .await
                    .iter()
                    .find(|recipe| recipe.id == request.id)
                    .cloned()
                    .ok_or_else(|| anyhow::anyhow!("recipe `{}` not found in any repository", request.id))?
            }
        }
    };

    let variant = request.variant.clone().or_else(|| {
        if request.variant.is_none() {
            recipe.default_variant().map(ToString::to_string)
        } else {
            None
        }
    });
    if let Some(variant) = &variant {
        if !recipe.has_variant(variant) {
            return Err(ApiError(anyhow::anyhow!(
                "recipe `{}` has no `{variant}` variant",
                recipe.id
            )));
        }
    }
    Ok((recipe, variant))
}

async fn list_repos(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let config = state.home.load_config()?;
    Ok(Json(json!({ "repos": config.repos })))
}

async fn add_repo(
    State(state): State<Arc<AppState>>,
    Json(request): Json<RepoRequest>,
) -> Result<Json<Value>, ApiError> {
    let name = request
        .name
        .filter(|name| !name.trim().is_empty())
        .unwrap_or_else(|| {
            request
                .url
                .trim_end_matches('/')
                .rsplit('/')
                .next()
                .unwrap_or("repo")
                .trim_end_matches(".git")
                .to_string()
        });
    let repo = state.home.add_repo(&name, &request.url).await?;
    state.reload_recipes().await;
    Ok(Json(json!(repo)))
}

async fn remove_repo(
    State(state): State<Arc<AppState>>,
    Path(name): Path<String>,
) -> Result<Json<Value>, ApiError> {
    let removed = state.home.remove_repo(&name)?;
    state.reload_recipes().await;
    Ok(Json(json!({ "removed": removed })))
}

async fn config(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let config = state.home.load_config()?;
    Ok(Json(json!(config)))
}

async fn connect(
    State(state): State<Arc<AppState>>,
    Json(request): Json<ConnectRequest>,
) -> Result<Json<Value>, ApiError> {
    let mut config = state.home.load_config()?;
    let url = request.url.trim_end_matches('/').to_string();
    config.cloud = Some(homeintosh_core::CloudConfig {
        url: url.clone(),
        token: request.token,
        agent_name: request.name,
        agent_id: None,
    });
    let repo_url = format!("{url}/api/repo.json");
    if !config.repos.iter().any(|repo| repo.url == repo_url) {
        config.repos.retain(|repo| repo.name != "homeintosh");
        config.repos.push(homeintosh_core::Repo {
            name: "homeintosh".into(),
            url: repo_url,
            kind: homeintosh_core::RepoKind::Http,
            last_sync: None,
            recipe_count: 0,
        });
    }
    state.home.save_config(&config)?;
    let _ = state.home.sync_all().await;
    state.reload_recipes().await;
    Ok(Json(json!({ "ok": true, "cloud": config.cloud })))
}
