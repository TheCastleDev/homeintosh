//! Outbound WebSocket bridge to the Cloudflare hub.
//!
//! The daemon dials out, so it works behind NAT and never needs an open port.

use crate::jobs;
use crate::state::AppState;
use futures_util::{SinkExt, StreamExt};
use homeintosh_core::recipe::parse_recipe;
use homeintosh_core::Recipe;
use serde_json::{json, Value};
use std::sync::atomic::Ordering;
use std::sync::Arc;
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use tracing::{info, warn};

pub async fn run(state: Arc<AppState>) {
    loop {
        let mut config = state.home.load_config().unwrap_or_default();
        let Some(mut cloud) = config.cloud.clone() else {
            state.cloud_connected.store(false, Ordering::Relaxed);
            tokio::time::sleep(std::time::Duration::from_secs(5)).await;
            continue;
        };
        if cloud.url.trim().is_empty() {
            state.cloud_connected.store(false, Ordering::Relaxed);
            tokio::time::sleep(std::time::Duration::from_secs(5)).await;
            continue;
        }

        if cloud.agent_id.as_deref().is_none_or(str::is_empty) {
            cloud.agent_id = Some(uuid::Uuid::new_v4().simple().to_string());
            config.cloud = Some(cloud.clone());
            if let Err(error) = state.home.save_config(&config) {
                warn!("could not persist this Mac's hub identity: {error:#}");
                tokio::time::sleep(std::time::Duration::from_secs(5)).await;
                continue;
            }
        }

        let agent_name = cloud
            .agent_name
            .clone()
            .filter(|name| !name.trim().is_empty())
            .unwrap_or_else(computer_name);
        let agent_id = cloud.agent_id.clone().unwrap_or_default();
        let url = agent_ws_url(&cloud.url, &agent_id, &agent_name);

        match tokio_tungstenite::connect_async(&url).await {
            Ok((socket, _)) => {
                state.cloud_connected.store(true, Ordering::Relaxed);
                info!("connected to hub as {agent_id}");
                if let Err(err) = session(socket, state.clone(), agent_id.clone(), agent_name).await {
                    warn!("hub session ended: {err:#}");
                }
            }
            Err(err) => {
                state.cloud_connected.store(false, Ordering::Relaxed);
                warn!("hub connection failed: {err}");
            }
        }
        state.cloud_connected.store(false, Ordering::Relaxed);
        tokio::time::sleep(std::time::Duration::from_secs(4)).await;
    }
}

async fn session(
    socket: tokio_tungstenite::WebSocketStream<
        tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
    >,
    state: Arc<AppState>,
    agent_id: String,
    agent_name: String,
) -> anyhow::Result<()> {
    let (mut sink, mut stream) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<String>();

    let writer = tokio::spawn(async move {
        while let Some(text) = rx.recv().await {
            if sink.send(Message::Text(text.into())).await.is_err() {
                break;
            }
        }
    });

    let installed: Vec<Value> = state
        .home
        .load_state()
        .map(|state| {
            state
                .installed
                .values()
                .map(|record| {
                    json!({
                        "id": record.id,
                        "version": record.version,
                        "variant": record.variant,
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    let recipe_count = state.recipes.read().await.len();
    let hello = json!({
        "type": "hello",
        "agent": {
            "id": agent_id,
            "name": agent_name,
            "platform": std::env::consts::OS,
            "arch": std::env::consts::ARCH,
            "daemon": homeintosh_core::VERSION,
        },
        "installed": installed,
        "recipes": recipe_count,
    });
    let _ = tx.send(hello.to_string());

    let mut events = state.events.subscribe();
    let event_tx = tx.clone();
    let state_forward = state.clone();
    let forward = tokio::spawn(async move {
        loop {
            match events.recv().await {
                Ok(job) => {
                    let finished = job.status != "running" && job.status != "queued";
                    let message = json!({ "type": "job", "job": job }).to_string();
                    if event_tx.send(message).is_err() {
                        break;
                    }
                    if finished {
                        // Keep the hub's installed list fresh after a package changes.
                        let installed: Vec<Value> = state_forward
                            .home
                            .load_state()
                            .map(|state| {
                                state
                                    .installed
                                    .values()
                                    .map(|record| {
                                        json!({
                                            "id": record.id,
                                            "version": record.version,
                                            "variant": record.variant,
                                        })
                                    })
                                    .collect()
                            })
                            .unwrap_or_default();
                        if event_tx
                            .send(json!({ "type": "installed", "installed": installed }).to_string())
                            .is_err()
                        {
                            break;
                        }
                    }
                }
                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                Err(_) => break,
            }
        }
    });

    let ping_tx = tx.clone();
    let ping = tokio::spawn(async move {
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(25)).await;
            if ping_tx.send(json!({ "type": "ping" }).to_string()).is_err() {
                break;
            }
        }
    });

    while let Some(message) = stream.next().await {
        let message = match message {
            Ok(message) => message,
            Err(err) => {
                tracing::debug!("hub read error: {err}");
                break;
            }
        };
        let text = match message {
            Message::Text(text) => text.to_string(),
            Message::Ping(_) | Message::Pong(_) | Message::Frame(_) => continue,
            Message::Binary(_) | Message::Close(_) => break,
        };
        let Ok(value) = serde_json::from_str::<Value>(&text) else {
            continue;
        };
        match value.get("type").and_then(Value::as_str) {
            Some("command") => {
                let state = state.clone();
                let tx = tx.clone();
                tokio::spawn(async move {
                    handle_command(state, tx, value).await;
                });
            }
            Some("ping") => {
                let _ = tx.send(json!({ "type": "pong" }).to_string());
            }
            Some("hello_ack") => {
                info!("hub accepted the agent");
            }
            _ => {}
        }
    }

    ping.abort();
    forward.abort();
    writer.abort();
    Ok(())
}

async fn handle_command(state: Arc<AppState>, tx: mpsc::UnboundedSender<String>, command: Value) {
    let command_id = command
        .get("commandId")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    let action = command
        .get("action")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    let payload = command.get("payload").cloned().unwrap_or_else(|| json!({}));
    let id = payload
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();

    let reply = |ok: bool, job_id: Option<String>, error: Option<String>| {
        let mut message = json!({
            "type": "ack",
            "commandId": command_id,
            "action": action,
            "ok": ok,
        });
        if let Some(job_id) = job_id {
            message["jobId"] = Value::String(job_id);
        }
        if let Some(error) = error {
            message["error"] = Value::String(error);
        }
        let _ = tx.send(message.to_string());
    };

    match action.as_str() {
        "install" | "update" => {
            let variant = payload
                .get("variant")
                .and_then(Value::as_str)
                .map(ToString::to_string);
            let recipe = match payload.get("recipe_md").and_then(Value::as_str) {
                Some(md) if !md.trim().is_empty() => match parse_recipe(md) {
                    Ok(recipe) => Some(recipe),
                    Err(err) => {
                        reply(false, None, Some(format!("invalid recipe: {err:#}")));
                        return;
                    }
                },
                _ => find_recipe(&state, &id).await,
            };
            let Some(recipe) = recipe else {
                reply(false, None, Some(format!("recipe `{id}` not found on this machine")));
                return;
            };
            let job = jobs::spawn_install(&state, recipe, variant, &action);
            reply(true, Some(job.id), None);
        }
        "uninstall" => {
            if id.is_empty() {
                reply(false, None, Some("missing package id".into()));
                return;
            }
            let name = payload
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or(&id)
                .to_string();
            let job = jobs::spawn_uninstall(&state, &id, &name);
            reply(true, Some(job.id), None);
        }
        "refresh" => {
            let job = jobs::spawn_refresh(&state);
            reply(true, Some(job.id), None);
        }
        "list" => {
            let installed: Vec<Value> = state
                .home
                .load_state()
                .map(|state| {
                    state
                        .installed
                        .values()
                        .map(|record| {
                            json!({
                                "id": record.id,
                                "version": record.version,
                                "variant": record.variant,
                            })
                        })
                        .collect()
                })
                .unwrap_or_default();
            let recipes: Vec<String> = state
                .recipes
                .read()
                .await
                .iter()
                .map(|recipe| recipe.id.clone())
                .collect();
            let _ = tx.send(
                json!({
                    "type": "snapshot",
                    "installed": installed,
                    "recipes": recipes,
                })
                .to_string(),
            );
            reply(true, None, None);
        }
        other => reply(false, None, Some(format!("unknown action `{other}`"))),
    }
}

async fn find_recipe(state: &Arc<AppState>, id: &str) -> Option<Recipe> {
    if id.is_empty() {
        return None;
    }
    if let Some(recipe) = state
        .recipes
        .read()
        .await
        .iter()
        .find(|recipe| recipe.id == id)
        .cloned()
    {
        return Some(recipe);
    }
    let _ = state.home.sync_all().await;
    state.reload_recipes().await;
    state
        .recipes
        .read()
        .await
        .iter()
        .find(|recipe| recipe.id == id)
        .cloned()
}

fn agent_ws_url(base: &str, id: &str, name: &str) -> String {
    let base = base.trim_end_matches('/');
    let base = if let Some(rest) = base.strip_prefix("https://") {
        format!("wss://{rest}")
    } else if let Some(rest) = base.strip_prefix("http://") {
        format!("ws://{rest}")
    } else {
        base.to_string()
    };
    format!("{base}/api/agent?agent={}&name={}", encode(id), encode(name))
}

fn encode(value: &str) -> String {
    let mut out = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.' | b'~') {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn computer_name() -> String {
    let output = std::process::Command::new("scutil")
        .args(["--get", "ComputerName"])
        .output();
    if let Ok(output) = output {
        let name = String::from_utf8_lossy(&output.stdout).trim().to_string();
        if !name.is_empty() {
            return name;
        }
    }
    std::env::var("HOSTNAME").unwrap_or_else(|_| "mac".into())
}
