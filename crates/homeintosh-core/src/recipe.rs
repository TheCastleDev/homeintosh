//! Recipe model and parser for the `---` front matter format.

use anyhow::{bail, Result};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Recipe {
    pub id: String,
    pub name: String,
    pub version: String,
    #[serde(default)]
    pub forge: Option<String>,
    pub creator: String,
    #[serde(default)]
    pub description: String,
    pub homepage: Option<String>,
    pub license: Option<String>,
    #[serde(default)]
    pub tags: Vec<String>,
    pub icon: Option<String>,
    pub bin: Option<BinVariant>,
    pub git: Option<GitVariant>,
    pub app: Option<AppVariant>,
    #[serde(default)]
    pub readme: String,
    /// Ordered shell commands to run after the selected variant is installed.
    #[serde(default)]
    pub postinstall: Vec<String>,
    /// Repository the recipe was found in (filled by the repository loader).
    pub source: Option<String>,
    /// Original markdown, useful to hand a recipe to another machine.
    pub raw: String,
}

/// A prebuilt archive or executable: a single download link and nothing else.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BinVariant {
    pub url: String,
}

/// A source build. The recipe only describes the repository and the ordered
/// list of commands Homeintosh must run to build and install it.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GitVariant {
    pub url: String,
    pub rev: Option<String>,
    #[serde(default, alias = "build")]
    pub commands: Vec<String>,
}

/// A macOS application bundle. The downloaded archive (`.zip`, `.tar.gz` or
/// `.dmg`) is inspected for a `.app` and that bundle is moved to
/// `/Applications`.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AppVariant {
    pub url: String,
    #[serde(default)]
    pub bundle: Option<String>,
}

#[derive(Debug, Clone)]
enum YamlValue {
    Str(String),
    List(Vec<String>),
    Map(BTreeMap<String, String>),
}

impl YamlValue {
    fn as_str(&self) -> Option<&str> {
        match self {
            YamlValue::Str(s) => Some(s.as_str()),
            _ => None,
        }
    }
}

/// Parse a recipe written as markdown with a `---` front matter block.
///
/// Supported shape (indentation is two spaces or any leading whitespace).
/// Exactly one variant is recommended; `bin` and `app` take a single download
/// link, while `git` takes a repository and the ordered commands to run:
///
/// ```text
/// ---
/// id: ripgrep
/// name: ripgrep
/// version: 14.1.1
/// creator: BurntSushi
/// tags: [cli, search]
/// bin: https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-apple-darwin.tar.gz
/// ---
/// # ripgrep
/// ```
///
/// ```text
/// ---
/// id: hello
/// name: Hello
/// git:
///   url: https://github.com/TheCastleDev/hello
///   rev: v1.0.0
///   commands:
///     - make
///     - make install PREFIX=$PREFIX
/// ---
/// ```
///
/// ```text
/// ---
/// id: stats
/// name: Stats
/// app: https://github.com/exelban/stats/releases/download/v2.11.0/Stats.dmg
/// ---
/// ```
pub fn parse_recipe(markdown: &str) -> Result<Recipe> {
    let markdown = markdown.replace("\r\n", "\n");
    let (meta, body) = match parse_frontmatter(&markdown) {
        Some(parts) => parts,
        None => bail!("recipe is missing a `---` front matter block"),
    };

    let name = str_field(&meta, &["name", "title"]);
    let id = str_field(&meta, &["id", "package", "slug"])
        .or_else(|| name.as_deref().map(slugify))
        .ok_or_else(|| anyhow::anyhow!("recipe needs an `id` or `name` field"))?;

    let description = str_field(&meta, &["description", "summary", "desc"])
        .unwrap_or_else(|| summary_from_body(&body));

    let bin = parse_bin(&meta)?;
    let git = parse_git(&meta)?;
    let app = parse_app(&meta)?;
    if bin.is_none() && git.is_none() && app.is_none() {
        bail!("recipe `{id}` declares none of the `bin`, `git` or `app` variants");
    }

    Ok(Recipe {
        id,
        name: name.unwrap_or_else(|| "unknown".into()),
        version: str_field(&meta, &["version", "tag", "rev"]).unwrap_or_else(|| "0.0.0".into()),
        forge: str_field(&meta, &["forge", "repository", "github", "gitlab", "codeberg"]),
        creator: str_field(&meta, &["creator", "author", "maintainer"]).unwrap_or_default(),
        description,
        homepage: str_field(&meta, &["homepage", "home", "website"]),
        license: str_field(&meta, &["license", "licence"]),
        tags: list_field(&meta, &["tags", "keywords"]),
        icon: str_field(&meta, &["icon", "icon_url"]),
        bin,
        git,
        app,
        readme: body.trim().to_string(),
        postinstall: list_field(&meta, &["postinstall", "post_install"]),
        source: None,
        raw: markdown,
    })
}

fn parse_bin(meta: &BTreeMap<String, YamlValue>) -> Result<Option<BinVariant>> {
    // Canonical form: `bin: https://…/tool.tar.gz`.
    if let Some(url) = scalar_url(meta, "bin") {
        return Ok(Some(BinVariant { url }));
    }
    // Accept the older map form for recipes already in the wild, but only the
    // download link is used.
    if let Some(map) = map_field(meta, "bin") {
        if let Some(url) = map.get("url").map(|url| url.trim()).filter(|url| !url.is_empty()) {
            return Ok(Some(BinVariant { url: url.to_string() }));
        }
    }
    if let Some(url) = str_field(meta, &["bin_url", "binary_url", "download_url"]) {
        return Ok(Some(BinVariant { url }));
    }
    Ok(None)
}

fn parse_app(meta: &BTreeMap<String, YamlValue>) -> Result<Option<AppVariant>> {
    if let Some(url) = scalar_url(meta, "app") {
        return Ok(Some(AppVariant { url, bundle: None }));
    }
    if let Some(map) = map_field(meta, "app") {
        if let Some(url) = map.get("url").map(|url| url.trim()).filter(|url| !url.is_empty()) {
            return Ok(Some(AppVariant {
                url: url.to_string(),
                bundle: map.get("bundle").or_else(|| map.get("name")).cloned(),
            }));
        }
    }
    if let Some(url) = str_field(meta, &["app_url", "dmg_url", "download_app"]) {
        return Ok(Some(AppVariant { url, bundle: None }));
    }
    Ok(None)
}

fn parse_git(meta: &BTreeMap<String, YamlValue>) -> Result<Option<GitVariant>> {
    if let Some(map) = map_field(meta, "git") {
        if let Some(url) = map.get("url").map(|url| url.trim()).filter(|url| !url.is_empty()) {
            let fallback = list_field(meta, &["git_commands", "git_build", "build"]);
            let commands = commands_from_map(map, &fallback);
            return Ok(Some(GitVariant {
                url: url.to_string(),
                rev: map.get("rev").cloned().filter(|s| !s.is_empty()),
                commands,
            }));
        }
    }
    if let Some(url) = str_field(meta, &["git_url", "source", "repo"]) {
        let mut commands = list_field(meta, &["git_commands", "git_build", "build"]);
        if commands.is_empty() {
            if let Some(cmd) = str_field(meta, &["commands", "build"]) {
                commands = split_commands(&cmd);
            }
        }
        return Ok(Some(GitVariant {
            url,
            rev: str_field(meta, &["git_rev", "rev"]),
            commands,
        }));
    }
    Ok(None)
}

fn scalar_url(meta: &BTreeMap<String, YamlValue>, key: &str) -> Option<String> {
    match meta.get(key) {
        Some(YamlValue::Str(value)) => {
            let value = value.trim();
            if value.is_empty() {
                None
            } else {
                Some(value.to_string())
            }
        }
        _ => None,
    }
}

fn commands_from_map(map: &BTreeMap<String, String>, fallback: &[String]) -> Vec<String> {
    // Accept `commands:` as the canonical list and the older `build:` spelling.
    let mut commands = Vec::new();
    for key in ["commands", "build", "install"] {
        if let Some(cmd) = map.get(key) {
            commands.extend(split_commands(cmd));
        }
    }
    let mut extra: Vec<(String, String)> = map
        .iter()
        .filter(|(k, _)| k.starts_with("command_") || k.starts_with("cmd_"))
        .map(|(k, v)| (k.clone(), v.clone()))
        .collect();
    extra.sort_by(|a, b| a.0.cmp(&b.0));
    for (_, cmd) in extra {
        commands.extend(split_commands(&cmd));
    }
    if commands.is_empty() {
        commands.extend_from_slice(fallback);
    }
    commands
}

fn split_commands(input: &str) -> Vec<String> {
    input
        .split('\n')
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(ToString::to_string)
        .collect()
}

fn parse_frontmatter(markdown: &str) -> Option<(BTreeMap<String, YamlValue>, String)> {
    let mut lines = markdown.lines();
    let first = lines.next()?;
    if first.trim() != "---" {
        return None;
    }

    let mut meta = BTreeMap::new();
    let mut top: BTreeMap<String, (String, Vec<String>)> = BTreeMap::new();
    let mut current: Option<String> = None;
    let mut body = String::new();
    let mut closed = false;

    for line in lines {
        if !closed {
            if line.trim() == "---" {
                closed = true;
                continue;
            }
            if line.trim().is_empty() || line.trim_start().starts_with('#') {
                continue;
            }
            let indent = line.chars().take_while(|c| *c == ' ' || *c == '\t').count();
            if indent > 0 {
                if let Some(key) = &current {
                    top.get_mut(key)
                        .map(|(_, lines)| lines.push(line.trim().to_string()));
                }
                continue;
            }
            if let Some((key, value)) = line.split_once(':') {
                let key = key.trim().to_string();
                let value = value.trim().to_string();
                top.insert(key.clone(), (value, Vec::new()));
                current = Some(key);
            }
        } else {
            body.push_str(line);
            body.push('\n');
        }
    }

    if !closed {
        return None;
    }

    for (key, (scalar, block)) in top {
        if !scalar.is_empty() {
            meta.insert(key, YamlValue::Str(unquote(&scalar)));
            continue;
        }
        if block.is_empty() {
            meta.insert(key, YamlValue::Str(String::new()));
            continue;
        }
        let non_empty: Vec<&String> = block.iter().filter(|l| !l.trim().is_empty()).collect();
        if non_empty.iter().all(|l| l.starts_with("- ")) {
            let values = non_empty
                .iter()
                .map(|l| unquote(l.trim_start_matches("- ").trim()))
                .collect();
            meta.insert(key, YamlValue::List(values));
        } else if non_empty
            .iter()
            .all(|l| l.starts_with("- ") || l.contains(':'))
        {
            let mut map = BTreeMap::new();
            let mut last_key: Option<String> = None;
            for line in non_empty {
                if let Some(item) = line.trim_start().strip_prefix("- ") {
                    if let Some(key) = &last_key {
                        let entry = map.entry(key.clone()).or_insert_with(String::new);
                        if !entry.is_empty() {
                            entry.push('\n');
                        }
                        entry.push_str(unquote(item.trim()).as_str());
                    }
                } else if let Some((k, v)) = line.split_once(':') {
                    let key = k.trim().to_string();
                    map.insert(
                        key.clone(),
                        unquote(v.trim().replace("\\n", "\n").as_str()),
                    );
                    last_key = Some(key);
                }
            }
            meta.insert(key, YamlValue::Map(map));
        } else {
            meta.insert(
                key,
                YamlValue::Str(block.join("\n").trim().to_string()),
            );
        }
    }

    Some((meta, body))
}

fn str_field(meta: &BTreeMap<String, YamlValue>, keys: &[&str]) -> Option<String> {
    for key in keys {
        if let Some(value) = meta.get(*key).and_then(YamlValue::as_str) {
            if !value.trim().is_empty() {
                return Some(value.trim().to_string());
            }
        }
    }
    None
}

fn list_field(meta: &BTreeMap<String, YamlValue>, keys: &[&str]) -> Vec<String> {
    for key in keys {
        match meta.get(*key) {
            Some(YamlValue::List(values)) => {
                return values.iter().map(|v| v.trim().to_string()).filter(|v| !v.is_empty()).collect()
            }
            Some(YamlValue::Str(value)) => {
                let value = value.trim().trim_start_matches('[').trim_end_matches(']');
                return value
                    .split(',')
                    .map(|v| unquote(v.trim()))
                    .filter(|v| !v.is_empty())
                    .collect();
            }
            _ => {}
        }
    }
    Vec::new()
}

fn map_field<'a>(
    meta: &'a BTreeMap<String, YamlValue>,
    key: &str,
) -> Option<&'a BTreeMap<String, String>> {
    match meta.get(key) {
        Some(YamlValue::Map(map)) => Some(map),
        _ => None,
    }
}

fn unquote(value: &str) -> String {
    let value = value.trim();
    if value.len() >= 2 {
        let bytes = value.as_bytes();
        if (bytes[0] == b'"' && bytes[value.len() - 1] == b'"')
            || (bytes[0] == b'\'' && bytes[value.len() - 1] == b'\'')
        {
            return value[1..value.len() - 1].to_string();
        }
    }
    value.to_string()
}

fn summary_from_body(body: &str) -> String {
    for line in body.lines() {
        let line = line.trim();
        if line.is_empty()
            || line.starts_with('#')
            || line.starts_with("```")
            || line.starts_with('>')
            || line.starts_with("![")
            || line.starts_with('|')
            || line.starts_with('[')
        {
            continue;
        }
        let clean = line
            .trim_start_matches(['-', '*', '+'])
            .trim()
            .replace("**", "")
            .replace('`', "");
        if clean.len() > 240 {
            return format!("{}…", &clean[..240]);
        }
        return clean;
    }
    String::new()
}

pub fn slugify(input: &str) -> String {
    let mut slug = String::with_capacity(input.len());
    let mut last_dash = false;
    for ch in input.chars() {
        if ch.is_ascii_alphanumeric() {
            slug.push(ch.to_ascii_lowercase());
            last_dash = false;
        } else if !last_dash {
            slug.push('-');
            last_dash = true;
        }
    }
    slug.trim_matches('-').to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_bin_git_and_app_recipes() {
        let md = r#"---
id: demo
name: Demo
version: 1.2.3
creator: someone
tags: [cli, test]
bin: https://example.com/demo-1.2.3.tar.gz
git:
  url: https://github.com/someone/demo
  rev: v1.2.3
  commands:
    - cargo build --release
app: https://example.com/Demo.dmg
---
# Demo

A demo package.
"#;
        let recipe = parse_recipe(md).unwrap();
        assert_eq!(recipe.id, "demo");
        assert_eq!(recipe.tags, vec!["cli", "test"]);
        assert_eq!(
            recipe.bin.unwrap().url,
            "https://example.com/demo-1.2.3.tar.gz"
        );
        assert_eq!(
            recipe.git.unwrap().commands,
            vec!["cargo build --release"]
        );
        assert_eq!(recipe.app.unwrap().url, "https://example.com/Demo.dmg");
        assert_eq!(recipe.description, "A demo package.");
    }

    #[test]
    fn parses_flat_keys() {
        let md = "---\nname: My Tool\nversion: 2\nbin_url: https://x/y\n---\nDesc goes here\n";
        let recipe = parse_recipe(md).unwrap();
        assert_eq!(recipe.id, "my-tool");
        assert_eq!(recipe.version, "2");
        assert!(recipe.bin.is_some());
    }

    #[test]
    fn parses_app_only_recipe() {
        let md = "---\nid: stats\nname: Stats\napp: https://example.com/Stats.dmg\n---\n";
        let recipe = parse_recipe(md).unwrap();
        assert!(recipe.app.is_some());
        assert!(recipe.bin.is_none());
        assert!(recipe.git.is_none());
    }
}
