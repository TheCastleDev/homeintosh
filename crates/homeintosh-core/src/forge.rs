//! Release metadata for public GitHub, GitLab and Codeberg repositories.

use anyhow::{bail, Context, Result};
use serde_json::Value;
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

#[derive(Debug, Clone)]
pub struct ReleaseAsset {
    pub name: String,
    pub url: String,
}

#[derive(Debug, Clone)]
pub struct ForgeRelease {
    pub version: String,
    pub page: String,
    pub assets: Vec<ReleaseAsset>,
}

#[derive(Debug, Clone, Copy)]
enum Provider {
    GitHub,
    GitLab,
    Codeberg,
}

static RELEASE_CACHE: OnceLock<Mutex<HashMap<String, (Instant, ForgeRelease)>>> = OnceLock::new();

pub async fn latest_release(repository: &str) -> Result<ForgeRelease> {
    let (provider, project) = parse_repository(repository)?;
    let key = format!("{provider:?}:{project}");
    if let Some((stored_at, release)) = RELEASE_CACHE
        .get_or_init(|| Mutex::new(HashMap::new()))
        .lock()
        .ok()
        .and_then(|cache| cache.get(&key).cloned())
    {
        if stored_at.elapsed() < Duration::from_secs(900) {
            return Ok(release);
        }
    }

    let (api_url, page_prefix) = match provider {
        Provider::GitHub => (
            format!("https://api.github.com/repos/{project}/releases/latest"),
            format!("https://github.com/{project}/releases/tag/"),
        ),
        Provider::GitLab => (
            format!("https://gitlab.com/api/v4/projects/{}/releases/permalink/latest", encode_path(&project)),
            format!("https://gitlab.com/{project}/-/releases/tag/"),
        ),
        Provider::Codeberg => (
            format!("https://codeberg.org/api/v1/repos/{project}/releases/latest"),
            format!("https://codeberg.org/{project}/releases/tag/"),
        ),
    };
    let client = reqwest::Client::builder()
        .user_agent(format!("homeintosh/{}", crate::VERSION))
        .timeout(Duration::from_secs(15))
        .build()?;
    let response = client
        .get(&api_url)
        .send()
        .await
        .with_context(|| format!("fetching latest release from {repository}"))?;
    if !response.status().is_success() {
        bail!("release lookup for {repository} returned HTTP {}", response.status());
    }
    let data: Value = response.json().await.context("parsing forge release metadata")?;
    let tag = value_string(&data, &["tag_name", "tag_name", "tag"]);
    if tag.is_empty() {
        bail!("the repository {repository} has no published release");
    }
    let page = value_string(&data, &["html_url"]);
    let page = if page.starts_with("http") { page } else { format!("{page_prefix}{tag}") };
    let asset_values = match provider {
        Provider::GitLab => data.pointer("/assets/links").and_then(Value::as_array),
        _ => data.get("assets").and_then(Value::as_array),
    };
    let assets = asset_values
        .into_iter()
        .flatten()
        .filter_map(|asset| {
            let name = value_string(asset, &["name", "link_name"]);
            let url = value_string(asset, &["browser_download_url", "direct_asset_url", "url"]);
            (!name.is_empty() && url.starts_with("http")).then_some(ReleaseAsset { name, url })
        })
        .collect();
    let release = ForgeRelease { version: tag, page, assets };
    if let Ok(mut cache) = RELEASE_CACHE.get_or_init(|| Mutex::new(HashMap::new())).lock() {
        cache.insert(key, (Instant::now(), release.clone()));
    }
    Ok(release)
}

pub async fn resolve_recipe(recipe: &mut crate::recipe::Recipe) -> Result<()> {
    let has_variables = raw_version_template(recipe).is_some()
        || recipe.version.contains("$release.")
        || recipe.bin.as_ref().is_some_and(|item| item.url.contains("$release."))
        || recipe.git.as_ref().is_some_and(|item| {
            item.url.contains("$release.")
                || item.rev.as_deref().is_some_and(|value| value.contains("$release."))
                || item.commands.iter().any(|value| value.contains("$release."))
        })
        || recipe.app.as_ref().is_some_and(|item| {
            item.url.contains("$release.")
                || item.bundle.as_deref().is_some_and(|value| value.contains("$release."))
        })
        || recipe.postinstall.iter().any(|value| value.contains("$release."));
    if !has_variables {
        return Ok(());
    }
    let repository = recipe
        .forge
        .as_deref()
        .ok_or_else(|| anyhow::anyhow!("release variables need a `forge:` repository URL"))?;
    let release = latest_release(repository).await?;
    let version_template = raw_version_template(recipe).unwrap_or_else(|| recipe.version.clone());
    recipe.version = expand(&version_template, &release)?;
    if let Some(bin) = &mut recipe.bin {
        bin.url = expand(&bin.url, &release)?;
    }
    if let Some(git) = &mut recipe.git {
        git.url = expand(&git.url, &release)?;
        if let Some(rev) = &mut git.rev {
            *rev = expand(rev, &release)?;
        }
        for command in &mut git.commands {
            *command = expand(command, &release)?;
        }
    }
    if let Some(app) = &mut recipe.app {
        app.url = expand(&app.url, &release)?;
        if let Some(bundle) = &mut app.bundle {
            *bundle = expand(bundle, &release)?;
        }
    }
    for command in &mut recipe.postinstall {
        *command = expand(command, &release)?;
    }
    Ok(())
}

pub async fn resolve_version(recipe: &mut crate::recipe::Recipe) -> Result<()> {
    let Some(template) = raw_version_template(recipe) else { return Ok(()); };
    let repository = recipe
        .forge
        .as_deref()
        .ok_or_else(|| anyhow::anyhow!("release variables need a `forge:` repository URL"))?;
    let release = latest_release(repository).await?;
    recipe.version = expand(&template, &release)?;
    Ok(())
}

fn raw_version_template(recipe: &crate::recipe::Recipe) -> Option<String> {
    if recipe.version.contains("$release.") {
        return Some(recipe.version.clone());
    }
    crate::recipe::parse_recipe(&recipe.raw)
        .ok()
        .map(|source| source.version)
        .filter(|value| value.contains("$release."))
}

pub fn expand(template: &str, release: &ForgeRelease) -> Result<String> {
    let mut output = template
        .replace("$release.version", &release.version)
        .replace("$release.tag", &release.version)
        .replace("$release.page", &release.page)
        .replace("$release.url", &release.page);

    // Extension-qualified variables select the matching release asset, for
    // example `$release.asset[.dmg]` or `$release.asset[macos-intel]`.
    while let Some(start) = output.find("$release.asset[") {
        let value_start = start + "$release.asset[".len();
        let Some(close_rel) = output[value_start..].find(']') else {
            bail!("release asset selector is missing a closing ]");
        };
        let close = value_start + close_rel;
        let selector = output[value_start..close].trim();
        let selected = select_asset(&release.assets, Some(selector))?;
        output.replace_range(start..=close, &selected);
    }
    if output.contains("$release.download") || output.contains("$release.asset") {
        let download = select_asset(&release.assets, None)?;
        output = output
            .replace("$release.download", &download)
            .replace("$release.asset", &download);
    }
    Ok(output)
}

fn select_asset(assets: &[ReleaseAsset], selector: Option<&str>) -> Result<String> {
    let selector = selector.unwrap_or_default().to_ascii_lowercase();
    let intel = assets.iter().filter(|asset| {
        let name = asset.name.to_ascii_lowercase();
        selector.is_empty() || name.contains(&selector)
    });
    let candidates: Vec<_> = intel.collect();
    if candidates.is_empty() {
        bail!("the latest release has no asset matching `{}`", selector);
    }
    let looks_intel = |name: &str| {
        let name = name.to_ascii_lowercase();
        name.contains("intel") || name.contains("x86_64") || name.contains("amd64") || name.contains("x64")
    };
    let compatible: Vec<_> = candidates.iter().copied().filter(|asset| !looks_arm(&asset.name)).collect();
    if compatible.is_empty() {
        bail!("the latest release only has Apple Silicon assets matching `{}`; Homeintosh requires an Intel build", selector);
    }
    let chosen = compatible
        .iter()
        .copied()
        .find(|asset| looks_intel(&asset.name))
        .or_else(|| compatible.iter().copied().find(|asset| {
            let name = asset.name.to_ascii_lowercase();
            name.contains("mac") || name.contains("darwin") || name.contains("osx")
        }))
        .unwrap_or(compatible[0]);
    Ok(chosen.url.clone())
}

fn looks_arm(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    name.contains("arm64") || name.contains("aarch64") || name.contains("apple-silicon") || name.contains("armv")
}

fn parse_repository(repository: &str) -> Result<(Provider, String)> {
    let source = repository.trim().trim_end_matches('/').trim_end_matches(".git");
    let source = source
        .strip_prefix("https://")
        .or_else(|| source.strip_prefix("http://"))
        .ok_or_else(|| anyhow::anyhow!("forge repository must be an HTTP(S) URL"))?;
    let (host, project) = source
        .split_once('/')
        .ok_or_else(|| anyhow::anyhow!("forge repository URL is missing its owner and project"))?;
    let project = project.trim_matches('/');
    let provider = match host.to_ascii_lowercase().as_str() {
        "github.com" => Provider::GitHub,
        "gitlab.com" => Provider::GitLab,
        "codeberg.org" => Provider::Codeberg,
        _ => bail!("unsupported forge host `{host}`; use GitHub, GitLab or Codeberg"),
    };
    if project.split('/').count() < 2 {
        bail!("forge repository URL needs an owner and project");
    }
    Ok((provider, project.to_string()))
}

fn encode_path(path: &str) -> String {
    path.replace('%', "%25").replace('/', "%2F")
}

fn value_string(value: &Value, keys: &[&str]) -> String {
    keys.iter()
        .find_map(|key| value.get(*key).and_then(Value::as_str))
        .unwrap_or_default()
        .trim()
        .to_string()
}
