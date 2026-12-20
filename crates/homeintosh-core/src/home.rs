//! Home directory layout, configuration and repositories.

use crate::recipe::{parse_recipe, Recipe};
use crate::state::State;
use anyhow::{bail, Context, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use tracing::{info, warn};
use walkdir::WalkDir;

pub const DEFAULT_REPO_URL: &str = "https://homeintosh.thecastledev.es/api/repo.json";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum RepoKind {
    Git,
    Http,
    Local,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Repo {
    pub name: String,
    pub url: String,
    #[serde(default = "default_kind")]
    pub kind: RepoKind,
    #[serde(default)]
    pub last_sync: Option<u64>,
    #[serde(default)]
    pub recipe_count: usize,
}

fn default_kind() -> RepoKind {
    RepoKind::Git
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct CloudConfig {
    pub url: String,
    pub token: String,
    #[serde(default)]
    pub agent_name: Option<String>,
    #[serde(default)]
    pub agent_id: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Config {
    #[serde(default)]
    pub repos: Vec<Repo>,
    #[serde(default)]
    pub cloud: Option<CloudConfig>,
}

#[derive(Debug, Clone)]
pub struct Home {
    pub root: PathBuf,
}

impl Home {
    pub fn discover() -> Result<Self> {
        let root = match std::env::var("HOMEINTOSH_ROOT") {
            Ok(value) if !value.trim().is_empty() => PathBuf::from(value),
            _ => {
                let home = std::env::var("HOME").context("HOME is not set")?;
                PathBuf::from(home).join(".homeintosh")
            }
        };
        let home = Self { root };
        home.ensure_layout()?;
        if !home.config_path().exists() {
            let config = Config {
                repos: vec![Repo {
                    name: "homeintosh".into(),
                    url: DEFAULT_REPO_URL.into(),
                    kind: RepoKind::Http,
                    last_sync: None,
                    recipe_count: 0,
                }],
                cloud: Some(CloudConfig {
                    url: "https://homeintosh.thecastledev.es".into(),
                    token: String::new(),
                    agent_name: None,
                    agent_id: None,
                }),
            };
            home.save_config(&config)?;
        } else {
            // Existing installations join the public hub automatically, without asking
            // users to copy a shared secret into the app or terminal.
            let mut config = home.load_config()?;
            if config.cloud.is_none() {
                config.cloud = Some(CloudConfig {
                    url: "https://homeintosh.thecastledev.es".into(),
                    token: String::new(),
                    agent_name: None,
                    agent_id: None,
                });
                home.save_config(&config)?;
            }
        }
        Ok(home)
    }

    pub fn with_root(root: impl Into<PathBuf>) -> Result<Self> {
        let home = Self { root: root.into() };
        home.ensure_layout()?;
        Ok(home)
    }

    fn ensure_layout(&self) -> Result<()> {
        for dir in [
            self.repos_dir(),
            self.cache_dir(),
            self.cellar_dir(),
            self.bin_dir(),
            self.src_dir(),
            self.tmp_dir(),
            self.root.join("recipes"),
        ] {
            std::fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
        }
        Ok(())
    }

    pub fn config_path(&self) -> PathBuf {
        self.root.join("config.json")
    }
    pub fn state_path(&self) -> PathBuf {
        self.root.join("state.json")
    }
    pub fn repos_dir(&self) -> PathBuf {
        self.root.join("repos")
    }
    pub fn cache_dir(&self) -> PathBuf {
        self.root.join("cache")
    }
    pub fn cellar_dir(&self) -> PathBuf {
        self.root.join("Cellar")
    }
    pub fn bin_dir(&self) -> PathBuf {
        self.root.join("bin")
    }
    pub fn src_dir(&self) -> PathBuf {
        self.root.join("src")
    }
    pub fn tmp_dir(&self) -> PathBuf {
        self.root.join("tmp")
    }
    pub fn local_recipes_dir(&self) -> PathBuf {
        self.root.join("recipes")
    }

    pub fn load_config(&self) -> Result<Config> {
        let text = std::fs::read_to_string(self.config_path()).unwrap_or_default();
        if text.trim().is_empty() {
            return Ok(Config::default());
        }
        serde_json::from_str(&text).context("parsing config.json")
    }

    pub fn save_config(&self, config: &Config) -> Result<()> {
        let text = serde_json::to_string_pretty(config)?;
        std::fs::write(self.config_path(), text).context("writing config.json")
    }

    pub fn load_state(&self) -> Result<State> {
        let text = std::fs::read_to_string(self.state_path()).unwrap_or_default();
        if text.trim().is_empty() {
            return Ok(State::default());
        }
        serde_json::from_str(&text).context("parsing state.json")
    }

    pub fn save_state(&self, state: &State) -> Result<()> {
        let text = serde_json::to_string_pretty(state)?;
        std::fs::write(self.state_path(), text).context("writing state.json")
    }

    pub async fn sync_all(&self) -> Result<Vec<(String, Result<usize>)>> {
        let mut config = self.load_config()?;
        let mut results = Vec::new();
        for repo in config.repos.iter_mut() {
            let result = self.sync_repo(repo).await;
            let count = match &result {
                Ok(count) => {
                    repo.last_sync = Some(crate::state::InstallRecord::now());
                    repo.recipe_count = *count;
                    *count
                }
                Err(err) => {
                    warn!("repo {} failed to sync: {err:#}", repo.name);
                    0
                }
            };
            results.push((repo.name.clone(), result.map(|_| count)));
        }
        self.save_config(&config)?;
        Ok(results)
    }

    pub async fn sync_repo(&self, repo: &Repo) -> Result<usize> {
        match repo.kind {
            RepoKind::Git => {
                let path = self.repos_dir().join(sanitize_name(&repo.name));
                if path.join(".git").exists() {
                    info!("pulling {}", repo.name);
                    run_git(&path, &["pull", "--ff-only", "--depth", "1"]).await?;
                } else {
                    if path.exists() {
                        std::fs::remove_dir_all(&path).ok();
                    }
                    info!("cloning {}", repo.url);
                    let dest = path.display().to_string();
                    run_git(&self.repos_dir(), &["clone", "--depth", "1", &repo.url, &dest])
                        .await?;
                }
                Ok(self.scan_dir_count(&path))
            }
            RepoKind::Http => {
                let client = reqwest::Client::builder()
                    .user_agent(format!("homeintosh/{}", crate::VERSION))
                    .timeout(std::time::Duration::from_secs(30))
                    .build()?;
                let response = client.get(&repo.url).send().await?;
                if !response.status().is_success() {
                    bail!("{} returned HTTP {}", repo.url, response.status());
                }
                let text = response.text().await?;
                let cache = self
                    .cache_dir()
                    .join(format!("{}.json", sanitize_name(&repo.name)));
                std::fs::write(&cache, &text)?;
                Ok(count_http_recipes(&text))
            }
            RepoKind::Local => {
                let path = PathBuf::from(&repo.url);
                if !path.exists() {
                    bail!("local repository {} does not exist", path.display());
                }
                Ok(self.scan_dir_count(&path))
            }
        }
    }

    pub async fn add_repo(&self, name: &str, url: &str) -> Result<Repo> {
        let kind = infer_kind(url);
        let mut config = self.load_config()?;
        config.repos.retain(|repo| repo.name != name);
        let repo = Repo {
            name: sanitize_name(name),
            url: url.to_string(),
            kind,
            last_sync: None,
            recipe_count: 0,
        };
        config.repos.push(repo.clone());
        self.save_config(&config)?;
        let _ = self.sync_repo(&repo).await;
        Ok(repo)
    }

    pub fn remove_repo(&self, name: &str) -> Result<bool> {
        let mut config = self.load_config()?;
        let before = config.repos.len();
        config.repos.retain(|repo| repo.name != name);
        self.save_config(&config)?;
        let path = self.repos_dir().join(sanitize_name(name));
        if path.exists() {
            std::fs::remove_dir_all(path).ok();
        }
        let cache = self.cache_dir().join(format!("{}.json", sanitize_name(name)));
        if cache.exists() {
            std::fs::remove_file(cache).ok();
        }
        Ok(before != config.repos.len())
    }

    /// Load every recipe from every configured repository plus the local
    /// `~/.homeintosh/recipes` folder. Later sources win on id collisions, so a
    /// local recipe can override one from a remote tap.
    pub fn load_recipes(&self) -> Result<Vec<Recipe>> {
        let config = self.load_config()?;
        let mut recipes: BTreeMap<String, Recipe> = BTreeMap::new();

        for repo in &config.repos {
            let found = match repo.kind {
                RepoKind::Http => {
                    let path = self
                        .cache_dir()
                        .join(format!("{}.json", sanitize_name(&repo.name)));
                    self.load_http_cache(&path, &repo.name)
                }
                _ => {
                    let path = match repo.kind {
                        RepoKind::Local => PathBuf::from(&repo.url),
                        _ => self.repos_dir().join(sanitize_name(&repo.name)),
                    };
                    self.scan_dir(&path, &repo.name)
                }
            };
            for recipe in found {
                recipes.insert(recipe.id.clone(), recipe);
            }
        }

        for recipe in self.scan_dir(&self.local_recipes_dir(), "local") {
            recipes.insert(recipe.id.clone(), recipe);
        }

        Ok(recipes.into_values().collect())
    }

    pub fn find_recipe(&self, id: &str) -> Result<Option<Recipe>> {
        Ok(self.load_recipes()?.into_iter().find(|r| r.id == id))
    }

    fn scan_dir(&self, dir: &Path, source: &str) -> Vec<Recipe> {
        if !dir.exists() {
            return Vec::new();
        }
        let recipes_dir = dir.join("recipes");
        let search_root = if recipes_dir.is_dir() {
            recipes_dir
        } else {
            dir.to_path_buf()
        };
        let mut recipes = Vec::new();
        let max_depth = if search_root == dir { 2 } else { 8 };
        for entry in WalkDir::new(&search_root)
            .max_depth(max_depth)
            .follow_links(false)
            .into_iter()
            .filter_entry(|entry| entry.file_name() != ".git")
            .filter_map(Result::ok)
        {
            let path = entry.path();
            if !path.is_file() || path.extension().and_then(|e| e.to_str()) != Some("md") {
                continue;
            }
            let Ok(text) = std::fs::read_to_string(path) else {
                continue;
            };
            match parse_recipe(&text) {
                Ok(mut recipe) => {
                    recipe.source = Some(source.to_string());
                    recipes.push(recipe);
                }
                Err(err) => {
                    warn!("skipping {}: {err}", path.display());
                }
            }
        }
        recipes
    }

    fn scan_dir_count(&self, dir: &Path) -> usize {
        self.scan_dir(dir, "count").len()
    }

    fn load_http_cache(&self, path: &Path, source: &str) -> Vec<Recipe> {
        let Ok(text) = std::fs::read_to_string(path) else {
            return Vec::new();
        };
        let value: serde_json::Value = match serde_json::from_str(&text) {
            Ok(value) => value,
            Err(err) => {
                warn!("invalid repo cache {}: {err}", path.display());
                return Vec::new();
            }
        };
        let mut entries: Vec<serde_json::Value> = Vec::new();
        match value {
            serde_json::Value::Array(items) => entries = items,
            serde_json::Value::Object(map) => {
                if let Some(serde_json::Value::Array(items)) = map.get("recipes") {
                    entries = items.clone();
                }
            }
            _ => {}
        }
        let mut recipes = Vec::new();
        for entry in entries {
            let (text, resolved_version) = match &entry {
                serde_json::Value::String(md) => (md.clone(), None),
                serde_json::Value::Object(map) => (
                    map.get("md").and_then(|v| v.as_str()).unwrap_or_default().to_string(),
                    map.get("version").and_then(|v| v.as_str()).map(ToString::to_string),
                ),
                _ => continue,
            };
            if text.trim().is_empty() {
                continue;
            }
            match parse_recipe(&text) {
                Ok(mut recipe) => {
                    if let Some(version) = resolved_version.filter(|value| !value.is_empty()) {
                        recipe.version = version;
                    }
                    recipe.source = Some(source.to_string());
                    recipes.push(recipe);
                }
                Err(err) => warn!("invalid recipe in {source}: {err}"),
            }
        }
        recipes
    }
}

fn count_http_recipes(text: &str) -> usize {
    serde_json::from_str::<serde_json::Value>(text)
        .ok()
        .map(|value| match value {
            serde_json::Value::Array(items) => items.len(),
            serde_json::Value::Object(map) => map
                .get("recipes")
                .and_then(|v| v.as_array())
                .map(|a| a.len())
                .unwrap_or(0),
            _ => 0,
        })
        .unwrap_or(0)
}

fn infer_kind(url: &str) -> RepoKind {
    let lower = url.to_lowercase();
    if lower.starts_with("file://")
        || lower.starts_with('/')
        || lower.starts_with("~/")
        || lower.starts_with('.')
    {
        RepoKind::Local
    } else if lower.ends_with(".git") || lower.contains("github.com/") || lower.contains("gitlab.com/") {
        RepoKind::Git
    } else {
        RepoKind::Http
    }
}

async fn run_git(dir: &Path, args: &[&str]) -> Result<()> {
    let output = tokio::process::Command::new("git")
        .args(args)
        .current_dir(dir)
        .output()
        .await
        .context("running git")?;
    if !output.status.success() {
        bail!(
            "git {} failed: {}",
            args.join(" "),
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    Ok(())
}

pub fn sanitize_name(name: &str) -> String {
    name.chars()
        .map(|ch| {
            if ch.is_ascii_alphanumeric() || ch == '-' || ch == '_' {
                ch.to_ascii_lowercase()
            } else {
                '-'
            }
        })
        .collect::<String>()
        .trim_matches('-')
        .to_string()
}
