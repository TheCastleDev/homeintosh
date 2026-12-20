//! Download / build and installation engine.

use crate::home::Home;
use crate::recipe::{AppVariant, BinVariant, GitVariant, Recipe};
use crate::state::InstallRecord;
use anyhow::{bail, Context, Result};
use flate2::read::GzDecoder;
use futures_util::StreamExt;
use sha2::{Digest, Sha256};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Arc;
use tokio::io::{AsyncBufReadExt, BufReader};
use tracing::info;
use walkdir::WalkDir;

#[derive(Debug, Clone)]
pub enum Progress {
    Stage(String),
    Download { downloaded: u64, total: Option<u64> },
    Log(String),
}

pub type ProgressFn = Arc<dyn Fn(Progress) + Send + Sync>;

pub fn no_progress() -> ProgressFn {
    Arc::new(|_| {})
}

impl Recipe {
    pub fn has_variant(&self, variant: &str) -> bool {
        match variant {
            "bin" => self.bin.is_some(),
            "git" => self.git.is_some(),
            "app" => self.app.is_some(),
            _ => false,
        }
    }

    pub fn default_variant(&self) -> Option<&'static str> {
        if self.app.is_some() {
            Some("app")
        } else if self.bin.is_some() {
            Some("bin")
        } else if self.git.is_some() {
            Some("git")
        } else {
            None
        }
    }
}

/// Install a recipe. Returns the record that was written to state.json.
pub async fn install(
    home: &Home,
    recipe: &Recipe,
    variant: Option<&str>,
    progress: ProgressFn,
) -> Result<InstallRecord> {
    let mut resolved_recipe = recipe.clone();
    crate::forge::resolve_recipe(&mut resolved_recipe).await?;
    let recipe = &resolved_recipe;
    let variant = variant
        .map(ToString::to_string)
        .or_else(|| recipe.default_variant().map(ToString::to_string))
        .ok_or_else(|| anyhow::anyhow!("recipe `{}` has no installable variant", recipe.id))?;

    let record = match variant.as_str() {
        "bin" => {
            let bin = recipe
                .bin
                .as_ref()
                .ok_or_else(|| anyhow::anyhow!("recipe `{}` has no bin variant", recipe.id))?;
            install_bin(home, recipe, bin, progress.clone()).await?
        }
        "git" => {
            let git = recipe
                .git
                .as_ref()
                .ok_or_else(|| anyhow::anyhow!("recipe `{}` has no git variant", recipe.id))?;
            install_git(home, recipe, git, progress.clone()).await?
        }
        "app" => {
            let app = recipe
                .app
                .as_ref()
                .ok_or_else(|| anyhow::anyhow!("recipe `{}` has no app variant", recipe.id))?;
            install_app(home, recipe, app, progress.clone()).await?
        }
        other => bail!("unknown variant `{other}` (expected app, bin or git)"),
    };

    for command in &recipe.postinstall {
        progress(Progress::Stage(format!("postinstall: {command}")));
        run_shell(
            home,
            &record.path,
            command,
            &[
                ("PREFIX", path_str(&record.path)),
                ("HOMEINTOSH_PREFIX", path_str(&record.path)),
                ("HOMEINTOSH_ID", recipe.id.as_str()),
            ],
            progress.clone(),
        )
        .await
        .with_context(|| format!("postinstall command failed: {command}"))?;
    }

    let mut state = home.load_state()?;
    state.installed.insert(recipe.id.clone(), record.clone());
    home.save_state(&state)?;
    progress(Progress::Stage(format!(
        "installed {} {} ({variant})",
        recipe.id, recipe.version
    )));
    Ok(record)
}

pub fn uninstall(home: &Home, id: &str) -> Result<InstallRecord> {
    let mut state = home.load_state()?;
    let record = state
        .installed
        .remove(id)
        .ok_or_else(|| anyhow::anyhow!("`{id}` is not installed"))?;
    remove_links(home, &record);
    if record.variant == "app" {
        remove_app_bundle(&record.path);
    }
    let cellar = home.cellar_dir().join(&record.id);
    if cellar.exists() {
        std::fs::remove_dir_all(&cellar).ok();
    }
    let src = home.src_dir().join(&record.id);
    if src.exists() {
        std::fs::remove_dir_all(&src).ok();
    }
    home.save_state(&state)?;
    Ok(record)
}

fn remove_links(home: &Home, record: &InstallRecord) {
    for binary in &record.binaries {
        if let Some(name) = binary.file_name() {
            let link = home.bin_dir().join(name);
            if link.is_symlink() || link.exists() {
                std::fs::remove_file(&link).ok();
            }
        }
    }
    // Also clear any symlink in bin/ that points inside this package's cellar.
    let prefix = home.cellar_dir().join(&record.id);
    if let Ok(entries) = std::fs::read_dir(home.bin_dir()) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_symlink() {
                if let Ok(target) = std::fs::read_link(&path) {
                    if target.starts_with(&prefix) {
                        std::fs::remove_file(&path).ok();
                    }
                }
            }
        }
    }
}

fn version_dir(home: &Home, recipe: &Recipe) -> PathBuf {
    home.cellar_dir()
        .join(&recipe.id)
        .join(sanitize_version(&recipe.version))
}

fn sanitize_version(version: &str) -> String {
    let cleaned: String = version
        .chars()
        .map(|ch| {
            if ch.is_ascii_alphanumeric() || ch == '.' || ch == '-' || ch == '+' {
                ch
            } else {
                '_'
            }
        })
        .collect();
    if cleaned.trim_matches(['.', '_']).is_empty() {
        "0".into()
    } else {
        cleaned
    }
}

async fn install_bin(
    home: &Home,
    recipe: &Recipe,
    variant: &BinVariant,
    progress: ProgressFn,
) -> Result<InstallRecord> {
    let url = render_url(&variant.url, recipe);
    info!("downloading {url}");
    progress(Progress::Stage(format!("downloading {}", recipe.name)));

    let tmp = home
        .tmp_dir()
        .join(format!("{}-{}", recipe.id, sanitize_version(&recipe.version)));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp)?;

    let filename = filename_from_url(&url);
    let download_path = tmp.join(&filename);
    let actual_sha = download(&url, &download_path, progress.clone()).await?;
    progress(Progress::Log(format!("downloaded {} ({actual_sha})", recipe.name)));

    let dest = version_dir(home, recipe);
    if dest.exists() {
        std::fs::remove_dir_all(&dest).ok();
    }
    std::fs::create_dir_all(&dest)?;

    progress(Progress::Stage("unpacking".into()));
    let lower = filename.to_lowercase();
    if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        let file = std::fs::File::open(&download_path)?;
        let mut archive = tar::Archive::new(GzDecoder::new(file));
        archive.unpack(&dest).context("extracting tar.gz archive")?;
    } else if lower.ends_with(".zip") {
        extract_zip(&download_path, &dest)?;
    } else {
        // A plain executable always lands in the cellar under the recipe id so
        // the resulting link in ~/.homeintosh/bin has the expected name.
        std::fs::copy(&download_path, dest.join(&recipe.id))?;
    }

    let binary = find_binary(&dest, &recipe.id)
        .ok_or_else(|| anyhow::anyhow!("could not find the binary for `{}`", recipe.id))?;
    make_executable(&binary)?;
    let links = link_binary(home, &binary)?;
    let _ = std::fs::remove_dir_all(&tmp);

    Ok(InstallRecord {
        id: recipe.id.clone(),
        version: recipe.version.clone(),
        variant: "bin".into(),
        path: dest,
        binaries: links,
        installed_at: InstallRecord::now(),
        recipe: Some(recipe.raw.clone()),
    })
}

async fn install_git(
    home: &Home,
    recipe: &Recipe,
    variant: &GitVariant,
    progress: ProgressFn,
) -> Result<InstallRecord> {
    let src = home.src_dir().join(&recipe.id);
    let url = &variant.url;
    progress(Progress::Stage(format!("fetching {}", recipe.name)));

    if src.join(".git").exists() {
        run_git(&src, &["fetch", "--depth", "1", "origin"], progress.clone()).await.ok();
    } else {
        if src.exists() {
            std::fs::remove_dir_all(&src).ok();
        }
        std::fs::create_dir_all(src.parent().unwrap_or(&home.src_dir()))?;
        let dest = src.display().to_string();
        run_git(
            &home.src_dir(),
            &["clone", "--depth", "1", url, &dest],
            progress.clone(),
        )
        .await
        .context("cloning git repository")?;
    }

    if let Some(rev) = variant.rev.as_deref().filter(|r| !r.trim().is_empty()) {
        progress(Progress::Log(format!("checking out {rev}")));
        let checkout = run_git(&src, &["checkout", "-f", rev], progress.clone()).await;
        if checkout.is_err() {
            run_git(&src, &["fetch", "--tags", "--depth", "1", "origin"], progress.clone()).await.ok();
            run_git(&src, &["checkout", "-f", rev], progress.clone())
                .await
                .with_context(|| format!("checking out `{rev}`"))?;
        }
    } else if src.join(".git").exists() {
        run_git(&src, &["pull", "--ff-only"], progress.clone()).await.ok();
    }

    let dest = version_dir(home, recipe);
    if dest.exists() {
        std::fs::remove_dir_all(&dest).ok();
    }
    std::fs::create_dir_all(&dest)?;

    let mut commands = variant.commands.clone();
    if commands.is_empty() {
        commands = detect_build(&src, &recipe.id);
    }
    if commands.is_empty() {
        bail!(
            "recipe `{}` has no git commands (add a `commands:` list)",
            recipe.id
        );
    }

    for command in &commands {
        progress(Progress::Stage(format!("building: {command}")));
        run_shell(
            home,
            &src,
            command,
            &[
                ("PREFIX", path_str(&dest)),
                ("HOMEINTOSH_PREFIX", path_str(&dest)),
                ("HOMEINTOSH_ID", recipe.id.as_str()),
            ],
            progress.clone(),
        )
        .await
        .with_context(|| format!("build command failed: {command}"))?;
    }

    let binary = find_git_binary(&src, &dest, &recipe.id).ok_or_else(|| {
        anyhow::anyhow!(
            "build finished but no binary named `{}` was found",
            recipe.id
        )
    })?;

    let installed_binary = if binary.starts_with(&dest) {
        binary
    } else {
        let target = dest.join(binary.file_name().unwrap_or_default());
        std::fs::copy(&binary, &target)
            .with_context(|| format!("copying {}", binary.display()))?;
        target
    };
    make_executable(&installed_binary)?;
    let links = link_binary(home, &installed_binary)?;

    Ok(InstallRecord {
        id: recipe.id.clone(),
        version: recipe.version.clone(),
        variant: "git".into(),
        path: dest,
        binaries: links,
        installed_at: InstallRecord::now(),
        recipe: Some(recipe.raw.clone()),
    })
}

/// Download a `.dmg`, `.zip` or `.tar.gz`, find the `.app` bundle inside and
/// move it to `/Applications`.
async fn install_app(
    home: &Home,
    recipe: &Recipe,
    variant: &AppVariant,
    progress: ProgressFn,
) -> Result<InstallRecord> {
    let url = render_url(&variant.url, recipe);
    info!("downloading app {url}");
    progress(Progress::Stage(format!(
        "downloading {}",
        recipe.name
    )));

    let selector = variant.bundle.as_deref();
    if let Some(local_path) = url.strip_prefix("file://") {
        let bundle = PathBuf::from(local_path);
        if bundle.is_dir() && bundle.extension().and_then(|ext| ext.to_str()) == Some("app") {
            let dest = copy_app_to_applications(&bundle, progress.clone())?;
            return Ok(InstallRecord {
                id: recipe.id.clone(),
                version: recipe.version.clone(),
                variant: "app".into(),
                path: dest,
                binaries: Vec::new(),
                installed_at: InstallRecord::now(),
                recipe: Some(recipe.raw.clone()),
            });
        }
        bail!("local app source `{local_path}` is not an .app bundle");
    }

    let tmp = home.tmp_dir().join(format!(
        "{}-{}-app",
        recipe.id,
        sanitize_version(&recipe.version)
    ));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp)?;

    let filename = filename_from_url(&url);
    let download_path = tmp.join(&filename);
    download(&url, &download_path, progress.clone()).await?;

    let lower = filename.to_lowercase();
    let extract_dir = tmp.join("extract");
    std::fs::create_dir_all(&extract_dir)?;

    let mut mount_point: Option<PathBuf> = None;
    let bundle = if lower.ends_with(".dmg") {
        let mount = tmp.join("mnt");
        std::fs::create_dir_all(&mount)?;
        progress(Progress::Stage("mounting disk image".into()));
        let status = Command::new("/usr/bin/hdiutil")
            .args(["attach", "-nobrowse", "-readonly", "-mountpoint"])
            .arg(&mount)
            .arg(&download_path)
            .status()
            .context("running hdiutil attach")?;
        if !status.success() {
            bail!("could not mount `{}`", filename);
        }
        mount_point = Some(mount.clone());
        find_app_bundle(&mount, &recipe.id, selector)
    } else if lower.ends_with(".zip") {
        progress(Progress::Stage("unpacking app".into()));
        extract_zip(&download_path, &extract_dir)?;
        find_app_bundle(&extract_dir, &recipe.id, selector)
    } else if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        progress(Progress::Stage("unpacking app".into()));
        let file = std::fs::File::open(&download_path)?;
        let mut archive = tar::Archive::new(GzDecoder::new(file));
        archive.unpack(&extract_dir).context("extracting app archive")?;
        find_app_bundle(&extract_dir, &recipe.id, selector)
    } else if lower.ends_with(".app") && is_zip_archive(&download_path)? {
        progress(Progress::Stage("unpacking app bundle".into()));
        extract_zip(&download_path, &extract_dir)?;
        find_app_bundle(&extract_dir, &recipe.id, selector)
    } else {
        None
    };

    let result = match bundle {
        Some(bundle) => copy_app_to_applications(&bundle, progress.clone()),
        None => Err(anyhow::anyhow!(
            "`{}` does not contain the requested .app bundle (expected a .app, .dmg, .zip or .tar.gz)",
            filename
        )),
    };

    if let Some(mount) = mount_point {
        let _ = Command::new("/usr/bin/hdiutil")
            .args(["detach", "-quiet"])
            .arg(&mount)
            .status();
    }
    let _ = std::fs::remove_dir_all(&tmp);

    let dest = result?;
    Ok(InstallRecord {
        id: recipe.id.clone(),
        version: recipe.version.clone(),
        variant: "app".into(),
        path: dest,
        binaries: Vec::new(),
        installed_at: InstallRecord::now(),
        recipe: Some(recipe.raw.clone()),
    })
}

fn find_app_bundle(root: &Path, id: &str, selector: Option<&str>) -> Option<PathBuf> {
    let mut found = Vec::new();
    collect_apps(root, 0, &mut found);
    if let Some(selector) = selector.map(str::trim).filter(|value| !value.is_empty()) {
        let selector_path = Path::new(selector);
        return found
            .iter()
            .find(|path| path.file_name().and_then(|name| name.to_str()) == Some(selector))
            .or_else(|| found.iter().find(|path| path.strip_prefix(root).ok() == Some(selector_path)))
            .cloned();
    }
    found
        .iter()
        .find(|path| {
            path.file_stem()
                .and_then(|stem| stem.to_str())
                .map(|stem| stem.eq_ignore_ascii_case(id))
                .unwrap_or(false)
        })
        .cloned()
        .or_else(|| found.into_iter().next())
}

fn is_zip_archive(path: &Path) -> Result<bool> {
    let mut file = std::fs::File::open(path)?;
    let mut signature = [0u8; 4];
    use std::io::Read;
    let count = file.read(&mut signature)?;
    Ok(count >= 2 && signature[0..2] == [0x50, 0x4b])
}

fn collect_apps(dir: &Path, depth: usize, out: &mut Vec<PathBuf>) {
    if depth > 5 {
        return;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        if !file_type.is_dir() {
            continue;
        }
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.ends_with(".app") {
            out.push(path);
        } else {
            collect_apps(&path, depth + 1, out);
        }
    }
}

fn copy_app_to_applications(bundle: &Path, progress: ProgressFn) -> Result<PathBuf> {
    let name = bundle
        .file_name()
        .ok_or_else(|| anyhow::anyhow!("app bundle has no name"))?;
    let dest = PathBuf::from("/Applications").join(name);
    progress(Progress::Stage(format!(
        "installing {} in /Applications",
        name.to_string_lossy()
    )));
    if dest.exists() {
        std::fs::remove_dir_all(&dest)
            .with_context(|| format!("replacing {}", dest.display()))?;
    }
    let status = Command::new("/usr/bin/ditto")
        .arg(bundle)
        .arg(&dest)
        .status()
        .context("running ditto")?;
    if !status.success() {
        bail!(
            "could not copy `{}` to /Applications (check permissions)",
            name.to_string_lossy()
        );
    }
    Ok(dest)
}

fn remove_app_bundle(path: &Path) {
    if path.extension().and_then(|ext| ext.to_str()) != Some("app") {
        return;
    }
    let in_applications = path
        .parent()
        .and_then(|parent| parent.file_name())
        .and_then(|name| name.to_str())
        .map(|name| name == "Applications")
        .unwrap_or(false);
    if in_applications {
        let _ = std::fs::remove_dir_all(path);
    }
}

async fn download(url: &str, dest: &Path, progress: ProgressFn) -> Result<String> {
    let client = reqwest::Client::builder()
        .user_agent(format!("homeintosh/{}", crate::VERSION))
        .redirect(reqwest::redirect::Policy::limited(10))
        .timeout(std::time::Duration::from_secs(600))
        .build()?;
    let response = client.get(url).send().await?;
    if !response.status().is_success() {
        bail!("download failed: HTTP {} for {url}", response.status());
    }
    let total = response.content_length();
    let mut file = tokio::fs::File::create(dest).await?;
    let mut stream = response.bytes_stream();
    let mut hasher = Sha256::new();
    let mut downloaded = 0u64;
    let mut last_report = 0u64;
    use tokio::io::AsyncWriteExt;
    while let Some(chunk) = stream.next().await {
        let chunk = chunk?;
        file.write_all(&chunk).await?;
        hasher.update(&chunk);
        downloaded += chunk.len() as u64;
        if downloaded - last_report > 256 * 1024 || total == Some(downloaded) {
            last_report = downloaded;
            progress(Progress::Download { downloaded, total });
        }
    }
    file.flush().await?;
    progress(Progress::Download { downloaded, total: total.or(Some(downloaded)) });
    Ok(hex::encode(hasher.finalize()))
}

fn extract_zip(path: &Path, dest: &Path) -> Result<()> {
    let file = std::fs::File::open(path)?;
    let mut archive = zip::ZipArchive::new(file)?;
    for index in 0..archive.len() {
        let mut entry = archive.by_index(index)?;
        let Some(relative) = entry.enclosed_name() else {
            continue;
        };
        let out = dest.join(relative);
        if entry.is_dir() {
            std::fs::create_dir_all(&out)?;
            continue;
        }
        if let Some(parent) = out.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let mut output = std::fs::File::create(&out)?;
        std::io::copy(&mut entry, &mut output)?;
        if let Some(mode) = entry.unix_mode() {
            std::fs::set_permissions(&out, std::fs::Permissions::from_mode(mode)).ok();
        }
    }
    Ok(())
}

fn find_binary(dest: &Path, id: &str) -> Option<PathBuf> {
    find_named(dest, id)
        .or_else(|| find_named(dest, &id.replace('-', "_")))
        .or_else(|| first_executable(dest))
}

fn find_named(root: &Path, name: &str) -> Option<PathBuf> {
    let mut fallback = None;
    for entry in WalkDir::new(root)
        .follow_links(false)
        .into_iter()
        .filter_map(Result::ok)
    {
        if entry.file_type().is_file() && entry.file_name().to_string_lossy() == name {
            let path = entry.into_path();
            if is_executable(&path) {
                return Some(path);
            }
            fallback.get_or_insert(path);
        }
    }
    fallback
}

fn first_executable(root: &Path) -> Option<PathBuf> {
    for entry in WalkDir::new(root)
        .follow_links(false)
        .into_iter()
        .filter_map(Result::ok)
    {
        if entry.file_type().is_file() && is_executable(entry.path()) {
            return Some(entry.into_path());
        }
    }
    None
}

fn find_git_binary(src: &Path, dest: &Path, id: &str) -> Option<PathBuf> {
    let candidates = [
        src.join("target/release").join(id),
        src.join("target/debug").join(id),
        src.join(id),
        src.join("bin").join(id),
        dest.join(id),
    ];
    for candidate in candidates {
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    find_named(dest, id).or_else(|| first_executable(dest))
}

fn link_binary(home: &Home, target: &Path) -> Result<Vec<PathBuf>> {
    let name = target
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| anyhow::anyhow!("binary has no file name"))?;
    let link = home.bin_dir().join(name);
    if link.exists() || link.is_symlink() {
        std::fs::remove_file(&link).ok();
    }
    let absolute = std::fs::canonicalize(target).unwrap_or_else(|_| target.to_path_buf());
    std::os::unix::fs::symlink(&absolute, &link)
        .with_context(|| format!("linking {} -> {}", link.display(), absolute.display()))?;
    Ok(vec![link])
}

fn is_executable(path: &Path) -> bool {
    std::fs::metadata(path)
        .map(|meta| meta.permissions().mode() & 0o111 != 0)
        .unwrap_or(false)
}

fn make_executable(path: &Path) -> Result<()> {
    let meta = std::fs::metadata(path)?;
    if meta.permissions().mode() & 0o111 == 0 {
        let mut perms = meta.permissions();
        perms.set_mode(0o755);
        std::fs::set_permissions(path, perms)?;
    }
    Ok(())
}

fn filename_from_url(url: &str) -> String {
    let path = url.split(['?', '#']).next().unwrap_or(url);
    let name = path.rsplit('/').next().unwrap_or("download");
    let name = name.trim();
    if name.is_empty() {
        "download".into()
    } else {
        name.to_string()
    }
}

fn render_url(template: &str, recipe: &Recipe) -> String {
    let arch = std::env::consts::ARCH;
    let alt = match arch {
        "x86_64" => "amd64",
        "aarch64" => "arm64",
        other => other,
    };
    template
        .replace("{version}", &recipe.version)
        .replace("{id}", &recipe.id)
        .replace("{name}", &recipe.name)
        .replace("{arch}", arch)
        .replace("{arch_alt}", alt)
        .replace("{os}", std::env::consts::OS)
}

fn detect_build(src: &Path, id: &str) -> Vec<String> {
    if src.join("Cargo.toml").exists() {
        return vec!["cargo build --release".into()];
    }
    if src.join("go.mod").exists() {
        return vec![format!("go build -o {id} .")];
    }
    if src.join("package.json").exists() {
        return vec!["npm install".into(), "npm run build".into()];
    }
    if src.join("Makefile").exists() || src.join("makefile").exists() {
        return vec!["make".into()];
    }
    if src.join("CMakeLists.txt").exists() {
        return vec!["cmake -B build -DCMAKE_BUILD_TYPE=Release".into(), "cmake --build build".into()];
    }
    Vec::new()
}

async fn run_git(dir: &Path, args: &[&str], progress: ProgressFn) -> Result<()> {
    let mut command = tokio::process::Command::new("git");
    command.args(args).current_dir(dir);
    run_command(command, progress).await
}

async fn run_shell(
    home: &Home,
    dir: &Path,
    script: &str,
    envs: &[(&str, &str)],
    progress: ProgressFn,
) -> Result<()> {
    let mut command = tokio::process::Command::new("sh");
    command.arg("-c").arg(script).current_dir(dir);
    let path = format!(
        "{}:{}",
        home.bin_dir().display(),
        std::env::var("PATH").unwrap_or_default()
    );
    command.env("PATH", path);
    for (key, value) in envs {
        command.env(key, value);
    }
    run_command(command, progress).await
}

async fn run_command(mut command: tokio::process::Command, progress: ProgressFn) -> Result<()> {
    command.stdout(std::process::Stdio::piped());
    command.stderr(std::process::Stdio::piped());
    let mut child = command.spawn().context("spawning command")?;
    let stdout = child.stdout.take();
    let stderr = child.stderr.take();

    let stdout_task = tokio::spawn(pump(stdout, progress.clone()));
    let stderr_task = tokio::spawn(pump(stderr, progress.clone()));
    let status = child.wait().await?;
    let _ = stdout_task.await;
    let _ = stderr_task.await;
    if !status.success() {
        bail!("command exited with {status}");
    }
    Ok(())
}

async fn pump<R: tokio::io::AsyncRead + Unpin + Send + 'static>(
    stream: Option<R>,
    progress: ProgressFn,
) {
    if let Some(stream) = stream {
        let mut lines = BufReader::new(stream).lines();
        while let Ok(Some(line)) = lines.next_line().await {
            progress(Progress::Log(line));
        }
    }
}

fn path_str(path: &Path) -> &str {
    path.to_str().unwrap_or_default()
}
