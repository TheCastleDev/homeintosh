mod api;
mod bridge;
mod jobs;
mod state;

use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand};
use homeintosh_core::install::{self, Progress};
use homeintosh_core::{Home, Recipe};
use std::sync::Arc;
use tracing_subscriber::EnvFilter;

#[derive(Parser)]
#[command(
    name = "homeintosh",
    version,
    about = "A Homebrew-like package manager for Intel Macs, with a web hub",
    long_about = None
)]
struct Cli {
    /// Port for the local API (the macOS app talks to it).
    #[arg(long, global = true, env = "HOMEINTOSH_PORT", default_value_t = 7788)]
    port: u16,

    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Subcommand)]
enum Command {
    /// Run the local daemon: HTTP API + cloud bridge.
    Serve {
        #[arg(long)]
        port: Option<u16>,
    },
    /// Install a recipe (app, bin or git depending on what it offers).
    Install {
        id: String,
        #[arg(long)]
        variant: Option<String>,
        #[arg(long)]
        git: bool,
        #[arg(long)]
        bin: bool,
        #[arg(long)]
        app: bool,
    },
    /// Remove an installed package.
    Uninstall { id: String },
    /// List recipes and installed packages.
    List {
        #[arg(long)]
        installed: bool,
        #[arg(long)]
        json: bool,
    },
    /// Search recipes by id, name, description or tags.
    Search { query: String },
    /// Show a recipe.
    Info { id: String },
    /// Manage repositories.
    Repo {
        #[command(subcommand)]
        command: RepoCommand,
    },
    /// Refresh every repository.
    Sync,
    /// Connect this machine to a Homeintosh web hub.
    Connect {
        url: String,
        token: Option<String>,
        #[arg(long)]
        name: Option<String>,
    },
    /// Show daemon paths, counts and cloud connection settings.
    Status,
}

#[derive(Subcommand)]
enum RepoCommand {
    /// Add a git tap, an HTTP repo.json or a local folder.
    Add { name: String, url: String },
    /// List configured repositories.
    List,
    /// Remove a repository.
    Remove { name: String },
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| EnvFilter::new("homeintoshd=info,homeintosh_core=info")),
        )
        .with_target(false)
        .init();

    let cli = Cli::parse();
    let home = Home::discover()?;

    match cli.command {
        None | Some(Command::Serve { .. }) => {
            let port = match cli.command {
                Some(Command::Serve { port: Some(port) }) => port,
                _ => cli.port,
            };
            serve(home, port).await
        }
        Some(Command::Install {
            id,
            variant,
            git,
            bin,
            app,
        }) => {
            let variant = if git {
                Some("git".to_string())
            } else if bin {
                Some("bin".to_string())
            } else if app {
                Some("app".to_string())
            } else {
                variant
            };
            let recipe = find_recipe(&home, &id).await?;
            println!(
                "installing {} {} ({})",
                recipe.id,
                recipe.version,
                variant.as_deref().unwrap_or("default")
            );
            let progress: homeintosh_core::ProgressFn = Arc::new(|event| match event {
                Progress::Stage(stage) => println!("  → {stage}"),
                Progress::Log(line) => println!("    {line}"),
                Progress::Download { downloaded, total } => {
                    if let Some(total) = total.filter(|total| *total > 0) {
                        print!(
                            "\r    {:.0}% ({:.1}/{:.1} MB)",
                            downloaded as f64 / total as f64 * 100.0,
                            downloaded as f64 / 1_048_576.0,
                            total as f64 / 1_048_576.0
                        );
                        use std::io::Write;
                        let _ = std::io::stdout().flush();
                    }
                }
            });
            let record = install::install(&home, &recipe, variant.as_deref(), progress).await?;
            println!(
                "\ninstalled {} {} in {}",
                record.id,
                record.version,
                record.path.display()
            );
            println!("binary links ({})", home.bin_dir().display());
            for link in &record.binaries {
                println!("  {}", link.display());
            }
            Ok(())
        }
        Some(Command::Uninstall { id }) => {
            let record = install::uninstall(&home, &id)?;
            println!("removed {} {}", record.id, record.version);
            Ok(())
        }
        Some(Command::List { installed, json }) => {
            if json {
                let state = home.load_state()?;
                println!("{}", serde_json::to_string_pretty(&state.installed)?);
                return Ok(());
            }
            let state = home.load_state()?;
            if installed {
                if state.installed.is_empty() {
                    println!("nothing installed yet");
                }
                for record in state.installed.values() {
                    println!(
                        "{:<28} {:<14} {:<5} {}",
                        record.id,
                        record.version,
                        record.variant,
                        record.path.display()
                    );
                }
                return Ok(());
            }
            let recipes = home.load_recipes()?;
            for recipe in recipes {
                let mark = if state.installed.contains_key(&recipe.id) {
                    "✓"
                } else {
                    " "
                };
                println!(
                    "{mark} {:<28} {:<12} {:<8} {}",
                    recipe.id,
                    recipe.version,
                    variants(&recipe),
                    truncate(&recipe.description, 64)
                );
            }
            Ok(())
        }
        Some(Command::Search { query }) => {
            let query = query.to_lowercase();
            for recipe in home.load_recipes()? {
                let haystack = format!(
                    "{} {} {} {}",
                    recipe.id,
                    recipe.name,
                    recipe.description,
                    recipe.tags.join(" ")
                )
                .to_lowercase();
                if haystack.contains(&query) {
                    println!(
                        "{:<28} {:<12} {}",
                        recipe.id,
                        recipe.version,
                        truncate(&recipe.description, 70)
                    );
                }
            }
            Ok(())
        }
        Some(Command::Info { id }) => {
            let recipe = find_recipe(&home, &id).await?;
            println!("{} ({})", recipe.name, recipe.id);
            println!("version:  {}", recipe.version);
            println!("creator:  {}", recipe.creator);
            println!("variants: {}", variants(&recipe));
            if let Some(homepage) = &recipe.homepage {
                println!("homepage: {homepage}");
            }
            if let Some(license) = &recipe.license {
                println!("license:  {license}");
            }
            println!("\n{}", recipe.description);
            if !recipe.readme.is_empty() {
                println!("\n{}", recipe.readme);
            }
            Ok(())
        }
        Some(Command::Repo { command }) => {
            match command {
                RepoCommand::Add { name, url } => {
                    let repo = home.add_repo(&name, &url).await?;
                    println!(
                        "added {} ({:?}) -> {}",
                        repo.name, repo.kind, repo.url
                    );
                }
                RepoCommand::List => {
                    let config = home.load_config()?;
                    for repo in config.repos {
                        println!(
                            "{:<20} {:<6} {:<45} {} recipes",
                            repo.name,
                            format!("{:?}", repo.kind).to_lowercase(),
                            repo.url,
                            repo.recipe_count
                        );
                    }
                }
                RepoCommand::Remove { name } => {
                    if home.remove_repo(&name)? {
                        println!("removed {name}");
                    } else {
                        println!("no repository named {name}");
                    }
                }
            }
            Ok(())
        }
        Some(Command::Sync) => {
            for (name, result) in home.sync_all().await? {
                match result {
                    Ok(count) => println!("{name}: {count} recipes"),
                    Err(err) => println!("{name}: failed ({err:#})"),
                }
            }
            Ok(())
        }
        Some(Command::Connect { url, token, name }) => {
            let url = url.trim_end_matches('/').to_string();
            let mut config = home.load_config()?;
            config.cloud = Some(homeintosh_core::CloudConfig {
                url: url.clone(),
                token: token.unwrap_or_default(),
                agent_name: name,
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
            home.save_config(&config)?;
            for (name, result) in home.sync_all().await? {
                match result {
                    Ok(count) => println!("{name}: {count} recipes"),
                    Err(err) => eprintln!("{name}: failed ({err:#})"),
                }
            }
            println!("connected to {url}");
            println!("run `homeintosh serve` (or open the app) to go online");
            Ok(())
        }
        Some(Command::Status) => {
            let config = home.load_config()?;
            let state = home.load_state()?;
            let recipes = home.load_recipes().unwrap_or_default().len();
            let status = serde_json::json!({
                "root": home.root.display().to_string(),
                "bin": home.bin_dir().display().to_string(),
                "recipes": recipes,
                "installed": state.installed.len(),
                "repositories": config.repos.len(),
                "cloud": config.cloud,
            });
            println!("{}", serde_json::to_string_pretty(&status)?);
            Ok(())
        }
    }
}

async fn serve(home: Home, port: u16) -> Result<()> {
    let state = state::AppState::new(home);
    state.reload_recipes().await;

    let sync_state = state.clone();
    tokio::spawn(async move {
        for (name, result) in sync_state.home.sync_all().await.unwrap_or_default() {
            match result {
                Ok(count) => tracing::info!("{name}: {count} recipes"),
                Err(err) => tracing::warn!("{name}: sync failed: {err:#}"),
            }
        }
        sync_state.reload_recipes().await;
    });

    let bridge_state = state.clone();
    tokio::spawn(async move {
        bridge::run(bridge_state).await;
    });

    println!("homeintosh {} · {}", homeintosh_core::VERSION, state.home.root.display());
    println!("local api: http://127.0.0.1:{port}");
    println!("bin:       {}", state.home.bin_dir().display());
    api::serve(state, port)
        .await
        .with_context(|| format!("serving on 127.0.0.1:{port}"))
}

async fn find_recipe(home: &Home, id: &str) -> Result<Recipe> {
    if let Some(recipe) = home.find_recipe(id)? {
        return Ok(recipe);
    }
    println!("recipe `{id}` is not cached, syncing repositories…");
    home.sync_all().await?;
    home.find_recipe(id)?
        .ok_or_else(|| anyhow::anyhow!("recipe `{id}` was not found in any repository"))
}

fn variants(recipe: &Recipe) -> String {
    let mut values = Vec::new();
    if recipe.app.is_some() {
        values.push("app");
    }
    if recipe.bin.is_some() {
        values.push("bin");
    }
    if recipe.git.is_some() {
        values.push("git");
    }
    values.join("+")
}

fn truncate(value: &str, max: usize) -> String {
    let mut chars = value.chars();
    let truncated: String = chars.by_ref().take(max).collect();
    if chars.next().is_some() {
        format!("{truncated}…")
    } else {
        truncated
    }
}

#[allow(dead_code)]
fn ensure_variant(variant: &str) -> Result<&str> {
    match variant {
        "app" | "bin" | "git" => Ok(variant),
        _ => bail!("unknown variant `{variant}`"),
    }
}
