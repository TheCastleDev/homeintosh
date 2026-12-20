/* Homeintosh dashboard — client logic */

// ------------------------------------------------------------------ //
// Types
// ------------------------------------------------------------------ //

interface Recipe {
  id: string;
  name: string;
  version: string;
  creator: string;
  description: string;
  homepage: string | null;
  license: string | null;
  tags: string[];
  architectures: Architecture[];
  md: string;
  readme: string;
  github: string | null;
  has_icon: number;
  installs: number;
  updated_at: number;
  owner_id: string | null;
  owner_handle: string | null;
  favorite_count: number;
  comment_count: number;
  bin: { url: string } | null;
  git: { url: string; rev: string; commands: string } | null;
  app: { url: string; bundle?: string } | null;
  postinstall: string[];
  forge: string | null;
}

interface CommentRecord {
  id: string;
  recipe_id: string;
  user_id: string;
  handle: string;
  body: string;
  created_at: number;
}

interface AgentInstalled {
  id: string;
  version: string;
  variant: string;
}

interface Agent {
  id: string;
  name: string;
  platform: string;
  arch: string;
  daemon: string;
  installed: AgentInstalled[];
  recipes?: number;
  last_seen: number;
  online: boolean;
}

interface Job {
  id: string;
  recipe_id: string;
  recipe_name: string;
  action: string;
  variant?: string | null;
  status: string;
  progress: number;
  stage: string;
  message: string;
  log: string[];
  started_at: number;
  finished_at?: number | null;
}

interface User {
  id: string;
  email: string;
  handle: string;
  created_at: number;
}

type View = "discover" | "docker" | "favorites" | "activity" | "publish";
type Filter = "app" | "bin" | "git" | "installed";
type Architecture = "intel" | "apple-silicon";
type ToastKind = "info" | "success" | "error";

interface Draft {
  id: string;
  name: string;
  version: string;
  creator: string;
  description: string;
  homepage: string;
  license: string;
  tags: string[];
  architectures: Architecture[];
  github_url: string;
  readme: string;
  icon_data_url: string;
  bin_url: string;
  app_url: string;
  app_bundle: string;
  forge_url: string;
  git_url: string;
  git_rev: string;
  git_commands: string;
  postinstall: string;
  release_assets: Array<{ name: string; url: string; size: number }>;
  warnings: string[];
}

// ------------------------------------------------------------------ //
// State
// ------------------------------------------------------------------ //

const TOKEN_KEY = "homeintosh.token";
const LOCAL_API = "http://127.0.0.1:7788";

const state = {
  token: localStorage.getItem(TOKEN_KEY) ?? "",
  user: null as User | null,
  isAdmin: false,
  favorites: new Set<string>(),
  recipes: [] as Recipe[],
  agents: [] as Agent[],
  localDaemonOnline: false,
  dockerReady: null as boolean | null,
  localSyncInFlight: false,
  activeAgentId: "local",
  jobs: new Map<string, Job>(),
  view: "discover" as View,
  filters: new Set<Filter>(),
  architectureFilters: new Set<Architecture>(),
  search: "",
  selectedId: null as string | null,
  dialogTab: "about" as "about" | "comments",
  comments: [] as CommentRecord[],
  commentsLoading: false,
  iconData: "",
  editingId: null as string | null,
  importGithub: "",
  authMode: "login" as "login" | "signup",
  pendingPublish: false,
  ws: null as WebSocket | null,
  wsRetry: null as number | null,
  bootDone: false,
};

let renderTimer: number | null = null;

// ------------------------------------------------------------------ //
// Helpers
// ------------------------------------------------------------------ //

function el<T extends HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) throw new Error(`missing element #${id}`);
  return node as T;
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => {
    switch (character) {
      case "&":
        return "&amp;";
      case "<":
        return "&lt;";
      case ">":
        return "&gt;";
      case '"':
        return "&quot;";
      default:
        return "&#39;";
    }
  });
}

function safeUrl(value: string): string {
  const trimmed = value.trim();
  if (/^(https?:\/\/|mailto:|\/)/i.test(trimmed)) return trimmed;
  return "#";
}

function initials(name: string): string {
  const words = name
    .replace(/[^A-Za-z0-9áéíóúüñÁÉÍÓÚÜÑ -]/g, " ")
    .split(/[\s-]+/)
    .filter(Boolean);
  if (!words.length) return "?";
  if (words.length === 1) return words[0].slice(0, 2).toUpperCase();
  return (words[0][0] + words[1][0]).toUpperCase();
}

function relativeTime(seconds: number): string {
  if (!seconds) return "—";
  const delta = Math.max(0, Math.floor(Date.now() / 1000) - seconds);
  if (delta < 60) return `hace ${delta}s`;
  if (delta < 3600) return `hace ${Math.floor(delta / 60)} min`;
  if (delta < 86400) return `hace ${Math.floor(delta / 3600)} h`;
  return `hace ${Math.floor(delta / 86400)} d`;
}

function stageLabel(stage: string): string {
  if (stage.startsWith("building:")) return `Preparando paquete Git: ${stage.slice("building:".length).trim()}`;
  if (stage.startsWith("postinstall:")) return `Postinstall: ${stage.slice("postinstall:".length).trim()}`;
  const labels: Record<string, string> = {
    queued: "En cola",
    starting: "Preparando",
    downloading: "Descargando",
    extracting: "Extrayendo",
    building: "Preparando paquete Git",
    installing: "Instalando",
    linking: "Enlazando binarios",
    installed: "Instalado",
    removing: "Desinstalando",
    removed: "Desinstalado",
    failed: "Error",
    ready: "Listo",
    "syncing repositories": "Sincronizando repositorios",
  };
  return labels[stage] ?? stage;
}

function actionLabel(action: string): string {
  const labels: Record<string, string> = {
    install: "Instalación",
    update: "Actualización",
    uninstall: "Desinstalación",
    refresh: "Sincronización",
  };
  return labels[action] ?? action;
}

function toast(message: string, kind: ToastKind = "info", title?: string): void {
  const root = el("toasts");
  const titles: Record<ToastKind, string> = { info: "Aviso", success: "Hecho", error: "Error" };
  const node = document.createElement("div");
  node.className = `toast ${kind}`;
  node.innerHTML = `<div><strong>${escapeHtml(title ?? titles[kind])}</strong>${escapeHtml(message)}</div>`;
  root.appendChild(node);
  window.setTimeout(() => {
    node.style.transition = "opacity .2s ease, transform .2s ease";
    node.style.opacity = "0";
    node.style.transform = "translateY(4px)";
    window.setTimeout(() => node.remove(), 220);
  }, 4200);
}

async function api<T>(path: string, options: RequestInit = {}): Promise<T> {
  const headers = new Headers(options.headers ?? {});
  if (options.body && !headers.has("content-type")) {
    headers.set("content-type", "application/json");
  }
  if (state.token) headers.set("authorization", `Bearer ${state.token}`);
  const response = await fetch(path, { ...options, headers });
  const text = await response.text();
  let data: unknown = null;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = text;
    }
  }
  if (!response.ok) {
    const message =
      data && typeof data === "object" && "error" in data
        ? String((data as { error: unknown }).error)
        : `Error ${response.status}`;
    throw new Error(message);
  }
  return data as T;
}

async function localApi<T>(path: string, options: RequestInit = {}): Promise<T> {
  const headers = new Headers(options.headers ?? {});
  if (options.body && !headers.has("content-type")) headers.set("content-type", "application/json");
  let response: Response;
  try {
    response = await fetch(`${LOCAL_API}${path}`, { ...options, headers, mode: "cors" });
  } catch {
    throw new Error("No encuentro Homeintosh en este Mac. Abre la app y vuelve a intentarlo.");
  }
  const text = await response.text();
  let data: unknown = null;
  if (text) {
    try { data = JSON.parse(text); } catch { data = text; }
  }
  if (!response.ok) {
    const message = data && typeof data === "object" && "error" in data
      ? String((data as { error: unknown }).error)
      : `Error ${response.status}`;
    throw new Error(message);
  }
  return data as T;
}

function iconUrl(recipe: Recipe): string {
  return `/api/icon/${encodeURIComponent(recipe.id)}?v=${recipe.updated_at || 0}`;
}

// ------------------------------------------------------------------ //
// Markdown
// ------------------------------------------------------------------ //

function inlineMarkdown(text: string): string {
  let out = escapeHtml(text);
  out = out.replace(
    /!\[([^\]]*)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)/g,
    (_match, alt: string, url: string) =>
      `<img alt="${alt}" src="${safeUrl(url)}" loading="lazy" />`,
  );
  out = out.replace(
    /\[([^\]]+)\]\(([^)\s]+)(?:\s+&quot;[^&]*&quot;)?\)/g,
    (_match, label: string, url: string) =>
      `<a href="${safeUrl(url)}" target="_blank" rel="noreferrer noopener">${label}</a>`,
  );
  out = out.replace(/`([^`]+)`/g, "<code>$1</code>");
  out = out.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
  out = out.replace(/__([^_]+)__/g, "<strong>$1</strong>");
  out = out.replace(/(^|[\s(])\*([^*\n]+)\*/g, "$1<em>$2</em>");
  out = out.replace(/~~([^~]+)~~/g, "<del>$1</del>");
  return out;
}

function renderMarkdown(source: string): string {
  if (!source.trim()) return '<p class="muted">Esta receta todavía no tiene README.</p>';
  const lines = source.replace(/\r\n/g, "\n").split("\n");
  const out: string[] = [];
  let paragraph: string[] = [];
  let list: string[] = [];
  let listType: "ul" | "ol" | null = null;
  let inCode = false;
  let code: string[] = [];

  const flushParagraph = () => {
    if (!paragraph.length) return;
    out.push(`<p>${inlineMarkdown(paragraph.join(" "))}</p>`);
    paragraph = [];
  };
  const flushList = () => {
    if (!list.length || !listType) return;
    out.push(`<${listType}>${list.join("")}</${listType}>`);
    list = [];
    listType = null;
  };

  for (const raw of lines) {
    if (raw.trimStart().startsWith("```")) {
      if (inCode) {
        out.push(`<pre><code>${escapeHtml(code.join("\n"))}</code></pre>`);
        code = [];
        inCode = false;
      } else {
        flushParagraph();
        flushList();
        inCode = true;
      }
      continue;
    }
    if (inCode) {
      code.push(raw);
      continue;
    }
    const line = raw.trimEnd();
    if (!line.trim()) {
      flushParagraph();
      flushList();
      continue;
    }
    const heading = line.match(/^(#{1,6})\s+(.*)$/);
    if (heading) {
      flushParagraph();
      flushList();
      const level = Math.min(heading[1].length + 1, 6);
      out.push(`<h${level}>${inlineMarkdown(heading[2])}</h${level}>`);
      continue;
    }
    if (/^\s*(?:-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
      flushParagraph();
      flushList();
      out.push("<hr />");
      continue;
    }
    const unordered = line.match(/^\s*[-*+]\s+(.*)$/);
    if (unordered) {
      flushParagraph();
      if (listType !== "ul") {
        flushList();
        listType = "ul";
      }
      list.push(`<li>${inlineMarkdown(unordered[1])}</li>`);
      continue;
    }
    const ordered = line.match(/^\s*\d+[.)]\s+(.*)$/);
    if (ordered) {
      flushParagraph();
      if (listType !== "ol") {
        flushList();
        listType = "ol";
      }
      list.push(`<li>${inlineMarkdown(ordered[1])}</li>`);
      continue;
    }
    const quote = line.match(/^\s*>\s?(.*)$/);
    if (quote) {
      flushParagraph();
      flushList();
      out.push(`<blockquote>${inlineMarkdown(quote[1])}</blockquote>`);
      continue;
    }
    flushList();
    paragraph.push(line.trim());
  }

  flushParagraph();
  flushList();
  if (inCode && code.length) {
    out.push(`<pre><code>${escapeHtml(code.join("\n"))}</code></pre>`);
  }
  return out.join("\n");
}

// ------------------------------------------------------------------ //
// Derived state
// ------------------------------------------------------------------ //

function activeAgent(): Agent | null {
  if (!state.agents.length) return null;
  const stored = state.agents.find((agent) => agent.id === state.activeAgentId);
  if (stored) return stored;
  const online = state.agents.find((agent) => agent.online);
  return online ?? state.agents[0];
}

function installedRecord(recipeId: string): AgentInstalled | null {
  return activeAgent()?.installed.find((item) => item.id === recipeId) ?? null;
}

function hasUpdate(recipe: Recipe): boolean {
  const record = installedRecord(recipe.id);
  const normalize = (version: string) => version.trim().replace(/^[vV]/, "");
  return Boolean(record && recipe.version && normalize(record.version) !== normalize(recipe.version));
}

function activeJob(recipeId: string): Job | null {
  for (const job of state.jobs.values()) {
    if (job.recipe_id === recipeId && (job.status === "running" || job.status === "queued")) {
      return job;
    }
  }
  return null;
}

function visibleRecipes(scope: View): Recipe[] {
  let list = [...state.recipes];
  if (scope === "favorites") {
    list = list.filter((recipe) => state.favorites.has(recipe.id));
  }
  const installKinds = [...state.filters].filter((filter) => filter !== "installed");
  if (installKinds.length) {
    list = list.filter((recipe) =>
      installKinds.some((filter) =>
        filter === "app" ? Boolean(recipe.app) : filter === "bin" ? Boolean(recipe.bin) : Boolean(recipe.git),
      ),
    );
  }
  if (state.filters.has("installed")) list = list.filter((recipe) => installedRecord(recipe.id));
  if (state.architectureFilters.size) {
    list = list.filter((recipe) => [...state.architectureFilters].some((architecture) => recipe.architectures?.includes(architecture)));
  }
  const needle = state.search.trim().toLowerCase();
  if (needle) {
    list = list.filter((recipe) => {
      const haystack = [
        recipe.id,
        recipe.name,
        recipe.description,
        recipe.creator,
        recipe.owner_handle ?? "",
        recipe.tags.join(" "),
      ]
        .join(" ")
        .toLowerCase();
      return haystack.includes(needle);
    });
  }
  return list.sort((left, right) => {
    const leftInstalled = installedRecord(left.id) ? 0 : 1;
    const rightInstalled = installedRecord(right.id) ? 0 : 1;
    if (leftInstalled !== rightInstalled) return leftInstalled - rightInstalled;
    return left.name.localeCompare(right.name, "es", { sensitivity: "base" });
  });
}

// ------------------------------------------------------------------ //
// Rendering
// ------------------------------------------------------------------ //

function scheduleRender(): void {
  if (renderTimer !== null) return;
  renderTimer = window.setTimeout(() => {
    renderTimer = null;
    renderAll();
  }, 110);
}

function renderAll(): void {
  renderStats();
  renderLocalDeviceStatus();
  renderAccount();
  renderRecipes();
  renderJobs();
  renderDockerStatus();
  renderAgents();
  renderMyRecipes();
  updateQueueCount();
}

function renderStats(): void {
  const installs = state.recipes.reduce((sum, recipe) => sum + (recipe.installs || 0), 0);
  el("stat-recipes").textContent = String(state.recipes.length);
  el("stat-installs").textContent = String(installs);
}

function renderAccount(): void {
  const account = el("account");
  if (state.user) {
    account.innerHTML = `
      <div class="who">
        <span class="avatar">${escapeHtml(initials(state.user.handle))}</span>
        <b>${escapeHtml(state.user.handle)}</b>
      </div>
      <button class="btn btn-ghost btn-sm" type="button" data-action="logout">Salir</button>
    `;
  } else {
    account.innerHTML = `
      <button class="btn btn-ghost btn-sm" type="button" data-action="login">Entrar</button>
      <button class="btn btn-primary btn-sm" type="button" data-action="signup">Crear cuenta</button>
    `;
  }
}

function renderLocalDeviceStatus(): void {
  const status = el("local-device-status");
  const dot = el("agent-dot");
  const online = state.localDaemonOnline;
  status.classList.toggle("is-online", online);
  status.classList.toggle("is-offline", !online);
  el("agent-label").textContent = online
    ? "Homeintosh abierto en este Mac"
    : "Homeintosh no está abierto en este Mac";
  dot.className = `agent-dot${online ? "" : " offline"}`;
}

function updateQueueCount(): void {
  const count = [...state.jobs.values()].filter(
    (job) => job.status === "running" || job.status === "queued",
  ).length;
  const badge = el("queue-count");
  badge.textContent = String(count);
  badge.hidden = count === 0;
}

function recipeCard(recipe: Recipe): string {
  const record = installedRecord(recipe.id);
  const job = activeJob(recipe.id);
  const update = hasUpdate(recipe);
  const favorite = state.favorites.has(recipe.id);
  const badges: string[] = [];
  if (record) badges.push('<span class="badge installed">Instalado</span>');
  if (update) badges.push('<span class="badge update">Actualizar</span>');
  if (recipe.app) badges.push('<span class="badge app">App</span>');
  if (recipe.bin) badges.push('<span class="badge bin">Binario</span>');
  if (recipe.git && !recipe.bin) badges.push('<span class="badge git">Fuente</span>');
  for (const architecture of recipe.architectures ?? ["intel"]) {
    badges.push(`<span class="badge architecture">${architecture === "intel" ? "Intel" : "Apple Silicon"}</span>`);
  }

  const tags = recipe.tags
    .slice(0, 4)
    .map((tag) => `<span class="tag">${escapeHtml(tag)}</span>`)
    .join("");

  const icon = recipe.has_icon
    ? `<img src="${iconUrl(recipe)}" alt="" loading="lazy" />`
    : escapeHtml(initials(recipe.name));

  return `
    <article class="card" data-recipe="${escapeHtml(recipe.id)}" tabindex="0">
      <div class="card-top">
        <div class="pkg-icon">${icon}</div>
        <div class="card-titles">
          <h3>${escapeHtml(recipe.name)}</h3>
          <p class="card-by">Por ${escapeHtml(recipe.creator || "desarrollador sin especificar")} · mantiene ${escapeHtml(recipe.owner_handle || "autoría desconocida")} · v${escapeHtml(recipe.version)}</p>
          ${badges.length ? `<div class="card-badges">${badges.join("")}</div>` : ""}
        </div>
        <button class="fav-btn${favorite ? " is-on" : ""}" type="button" data-action="favorite" data-id="${escapeHtml(recipe.id)}" aria-label="${favorite ? "Quitar de favoritos" : "Añadir a favoritos"}" title="${favorite ? "Quitar de favoritos" : "Añadir a favoritos"}">${favorite ? "♥" : "♡"}</button>
      </div>
      <p class="card-desc">${escapeHtml(recipe.description || "Sin descripción todavía.")}</p>
      <div class="tags">${tags}</div>
      <div class="card-foot">
        <div class="card-meta">
          <span title="Instalaciones">↓ ${recipe.installs}</span>
          <span title="Comentarios">💬 ${recipe.comment_count}</span>
          <span title="Favoritos">♥ ${recipe.favorite_count}</span>
        </div>
        <div class="card-actions">${cardActions(recipe, record, update, job)}</div>
      </div>
      ${
        job
          ? `<div class="card-progress">
              <div class="row"><span>${escapeHtml(stageLabel(job.stage))}</span><b>${Math.round(job.progress * 100)}%</b></div>
              ${progressBar(job.progress, job.status)}
            </div>`
          : ""
      }
    </article>
  `;
}

function cardActions(
  recipe: Recipe,
  record: AgentInstalled | null,
  update: boolean,
  job: Job | null,
): string {
  if (job) {
    return `<span class="badge bin">En curso</span>`;
  }
  if (record) {
    const parts: string[] = [];
    if (update) {
      parts.push(
        `<button class="btn btn-primary btn-sm" type="button" data-action="update" data-id="${escapeHtml(recipe.id)}">Actualizar</button>`,
      );
    }
    parts.push(
      `<button class="btn btn-danger btn-sm" type="button" data-action="uninstall" data-id="${escapeHtml(recipe.id)}">Quitar</button>`,
    );
    return parts.join("");
  }
  const parts: string[] = [];
  if (recipe.app) {
    parts.push(
      `<button class="btn btn-primary btn-sm" type="button" data-action="install" data-variant="app" data-id="${escapeHtml(recipe.id)}">Instalar app</button>`,
    );
  }
  if (recipe.bin) {
    parts.push(
      `<button class="btn ${recipe.app ? "btn-secondary" : "btn-primary"} btn-sm" type="button" data-action="install" data-variant="bin" data-id="${escapeHtml(recipe.id)}">Instalar</button>`,
    );
  }
  if (recipe.git) {
    parts.push(
      `<button class="btn ${recipe.app || recipe.bin ? "btn-secondary" : "btn-primary"} btn-sm" type="button" data-action="install" data-variant="git" data-id="${escapeHtml(recipe.id)}">Instalar paquete Git</button>`,
    );
  }
  return parts.join("");
}

function progressBar(value: number, status?: string): string {
  const failed = status === "failed";
  const done = status === "done";
  const queued = status === "queued";
  const pct = Math.max(2, Math.min(100, Math.round(value * 100)));
  return `<div class="progress${failed ? " failed" : done ? " done" : queued ? " indeterminate" : ""}"><i style="width:${pct}%"></i></div>`;
}

function renderRecipes(): void {
  const discover = visibleRecipes("discover");
  const favorites = visibleRecipes("favorites");

  el("recipe-grid").innerHTML = discover.map(recipeCard).join("");
  el("favorites-grid").innerHTML = favorites.map(recipeCard).join("");

  const discoverEmpty = el("discover-empty");
  if (discover.length) {
    discoverEmpty.hidden = true;
  } else {
    discoverEmpty.hidden = false;
    if (!state.recipes.length) {
      discoverEmpty.innerHTML = `
        <h3>El catálogo está vacío</h3>
        <p>Publica la primera receta y aparecerá aquí, lista para instalar.</p>
        <button class="btn btn-primary" type="button" data-action="go-publish">Publicar una receta</button>
      `;
    } else {
      discoverEmpty.innerHTML = `
        <h3>No hay coincidencias</h3>
        <p>Prueba con otra búsqueda o cambia el filtro.</p>
      `;
    }
  }

  const favoritesEmpty = el("favorites-empty");
  if (favorites.length || !state.favorites.size) {
    favoritesEmpty.hidden = favorites.length > 0;
  } else {
    favoritesEmpty.hidden = false;
  }
}

function renderJobs(): void {
  const jobs = [...state.jobs.values()]
    .sort((left, right) => right.started_at - left.started_at)
    .slice(0, 30);
  const list = el("jobs-list");
  const empty = el("jobs-empty");
  const summary = el("jobs-summary");

  if (!jobs.length) {
    list.innerHTML = "";
    empty.hidden = false;
    summary.textContent = "Sin actividad";
    return;
  }

  empty.hidden = true;
  const running = jobs.filter((job) => job.status === "running" || job.status === "queued").length;
  summary.textContent = running ? `${running} en curso` : "Sin trabajos en curso";

  list.innerHTML = jobs
    .map((job) => {
      const pct =
        job.status === "done"
          ? "100%"
          : job.status === "queued"
            ? "En cola"
            : `${Math.round(job.progress * 100)}%`;
      const statusClass =
        job.status === "failed" ? "failed" : job.status === "done" ? "done" : "";
      const statusText =
        job.status === "failed"
          ? "Error"
          : job.status === "done"
            ? "Listo"
            : job.status === "queued"
              ? "En cola"
              : "En curso";
      const log = job.log.length
        ? `<details class="job-log"><summary>Ver registro</summary><pre>${escapeHtml(job.log.join("\n"))}</pre></details>`
        : "";
      return `
        <div class="job">
          <div class="job-head">
            <span class="job-title">${escapeHtml(job.recipe_name || job.recipe_id)}</span>
            <span class="job-action">${escapeHtml(actionLabel(job.action))}</span>
            <span class="job-status ${statusClass}">${statusText}</span>
          </div>
          ${progressBar(job.status === "queued" ? 0 : job.progress, job.status)}
          <div class="job-sub">
            <span>${escapeHtml(stageLabel(job.stage))}</span>
            ${job.message && (job.status === "done" || job.status === "failed") ? `<span class="muted">· ${escapeHtml(job.message)}</span>` : ""}
            <span class="pct">${pct}</span>
          </div>
          ${log}
        </div>
      `;
    })
    .join("");
}

function renderDockerStatus(): void {
  const ready = state.dockerReady;
  el("docker-title").textContent = ready === null
    ? "Docker todavía no se ha comprobado"
    : ready ? "Docker está instalado y listo" : "Docker no está listo en este Mac";
  el("docker-description").textContent = ready === null
    ? "Comprueba la instalación local para ver si Docker Desktop está instalado y en ejecución."
    : ready ? "El daemon Docker local responde correctamente."
      : "Abre la receta de Docker para instalar Docker Desktop o ver cómo configurarlo.";
  el<HTMLButtonElement>("docker-action").textContent = ready ? "Volver a comprobar" : "Abrir receta de Docker";
}

async function checkDocker(): Promise<void> {
  if (!state.localDaemonOnline) {
    toast("Abre Homeintosh en este Mac para comprobar Docker.", "info");
    return;
  }
  const button = el<HTMLButtonElement>("docker-action");
  button.disabled = true;
  button.textContent = "Comprobando…";
  try {
    const result = await localApi<{ installed: boolean; configured: boolean }>("/api/docker");
    state.dockerReady = result.installed && result.configured;
    renderDockerStatus();
    if (!state.dockerReady) {
      const recipe = state.recipes.find((item) => item.id === "docker" || item.name.toLowerCase() === "docker desktop")
        ?? state.recipes.find((item) => item.id.includes("docker") || item.name.toLowerCase().includes("docker"));
      if (recipe) openRecipe(recipe.id);
      else toast("No hay una receta de Docker en el catálogo todavía.", "info");
    }
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  } finally {
    button.disabled = false;
    renderDockerStatus();
  }
}

function renderAgents(): void {
  const list = el("agents-list");
  const empty = el("agents-empty");
  if (!state.user || !state.agents.length) {
    list.innerHTML = "";
    empty.hidden = false;
    return;
  }
  empty.hidden = true;
  list.innerHTML = state.agents
    .map((agent) => {
      const platform = agent.platform === "darwin" ? "macOS" : agent.platform || "macOS";
      return `
        <div class="agent-row">
          <span class="agent-dot${agent.online ? "" : " offline"}"></span>
          <div class="info">
            <b>${escapeHtml(agent.name)}</b>
            <span>${escapeHtml(platform)} ${escapeHtml(agent.arch || "")} · ${agent.installed.length} paquetes${agent.online ? "" : ` · ${relativeTime(agent.last_seen)}`}</span>
          </div>
          <span class="pill${agent.online ? " online" : ""}">${agent.online ? "Online" : "Offline"}</span>
        </div>
      `;
    })
    .join("");
}

function renderMyRecipes(): void {
  const container = el("my-recipes");
  const empty = el("my-recipes-empty");
  if (!state.user) {
    container.innerHTML = "";
    empty.hidden = false;
    return;
  }
  const mine = state.recipes.filter(
    (recipe) => state.isAdmin || recipe.owner_id === state.user?.id,
  );
  if (!mine.length) {
    container.innerHTML = "";
    empty.hidden = false;
    return;
  }
  empty.hidden = true;
  container.innerHTML = mine
    .map(
      (recipe) => `
        <div class="my-recipe">
          <div class="info">
            <b>${escapeHtml(recipe.name)}</b>
            <span>v${escapeHtml(recipe.version)} · ${recipe.installs} instalaciones</span>
          </div>
          <button class="icon-btn" type="button" data-action="edit" data-id="${escapeHtml(recipe.id)}" title="Editar">✎</button>
          <button class="icon-btn" type="button" data-action="delete-recipe" data-id="${escapeHtml(recipe.id)}" title="Retirar">🗑</button>
        </div>
      `,
    )
    .join("");
}

// ------------------------------------------------------------------ //
// Recipe dialog
// ------------------------------------------------------------------ //

function currentRecipe(): Recipe | null {
  return state.selectedId ? state.recipes.find((recipe) => recipe.id === state.selectedId) ?? null : null;
}

function openRecipe(id: string): void {
  const recipe = state.recipes.find((item) => item.id === id);
  if (!recipe) return;
  state.selectedId = id;
  state.dialogTab = "about";
  state.comments = [];
  state.commentsLoading = true;
  renderRecipeDialog();
  const dialog = el<HTMLDialogElement>("recipe-dialog");
  if (!dialog.open) dialog.showModal();
  loadComments(id);
}

async function loadComments(recipeId: string): Promise<void> {
  try {
    const response = await api<{ comments: CommentRecord[] }>(
      `/api/comments?recipe=${encodeURIComponent(recipeId)}`,
    );
    if (state.selectedId !== recipeId) return;
    state.comments = response.comments;
  } catch {
    state.comments = [];
  } finally {
    if (state.selectedId === recipeId) {
      state.commentsLoading = false;
      renderRecipeDialog();
    }
  }
}

function renderRecipeDialog(): void {
  const recipe = currentRecipe();
  if (!recipe) return;
  const body = el("recipe-body");
  const record = installedRecord(recipe.id);
  const recipeJobs = [...state.jobs.values()]
    .filter((job) => job.recipe_id === recipe.id)
    .sort((left, right) => right.started_at - left.started_at);
  const latestJob = recipeJobs[0] ?? null;
  const update = hasUpdate(recipe);
  const favorite = state.favorites.has(recipe.id);
  const agent = activeAgent();
  const icon = recipe.has_icon
    ? `<img src="${iconUrl(recipe)}" alt="" />`
    : escapeHtml(initials(recipe.name));

  const actions: string[] = [];
  if (record) {
    if (update) {
      actions.push(
        `<button class="btn btn-primary" type="button" data-action="update" data-id="${escapeHtml(recipe.id)}">Actualizar a v${escapeHtml(recipe.version)}</button>`,
      );
    }
    actions.push(
      `<button class="btn btn-danger" type="button" data-action="uninstall" data-id="${escapeHtml(recipe.id)}">Desinstalar</button>`,
    );
  } else {
    if (recipe.app) {
      actions.push(
        `<button class="btn btn-primary" type="button" data-action="install" data-variant="app" data-id="${escapeHtml(recipe.id)}">Instalar en /Applications</button>`,
      );
    }
    if (recipe.bin) {
      actions.push(
        `<button class="btn ${recipe.app ? "btn-secondary" : "btn-primary"}" type="button" data-action="install" data-variant="bin" data-id="${escapeHtml(recipe.id)}">Instalar binario</button>`,
      );
    }
    if (recipe.git) {
      actions.push(
        `<button class="btn btn-secondary" type="button" data-action="install" data-variant="git" data-id="${escapeHtml(recipe.id)}">Instalar paquete Git</button>`,
      );
    }
  }

  const target = agent
    ? `<span class="target"><span class="agent-dot${agent.online ? "" : " offline"}"></span>${escapeHtml(agent.name)}${agent.online ? "" : " · desconectada"}</span>`
    : `<span class="target">Conecta una Mac para instalar</span>`;

  const about = `
    <div class="recipe-pane">
      ${recipe.description ? `<p class="recipe-desc">${escapeHtml(recipe.description)}</p>` : ""}
      <div class="recipe-facts">
        <div class="fact"><span>Versión</span><b>${escapeHtml(recipe.version)}</b></div>
        <div class="fact"><span>Licencia</span><b>${escapeHtml(recipe.license || "—")}</b></div>
        <div class="fact"><span>Desarrollador original</span><b>${escapeHtml(recipe.creator || "—")}</b></div>
        <div class="fact"><span>Mantenedor en Homeintosh</span><b>${escapeHtml(recipe.owner_handle || "—")}</b></div>
        <div class="fact"><span>Instalaciones</span><b>${recipe.installs}</b></div>
        <div class="fact"><span>Variantes</span><b>${[recipe.app ? "app" : "", recipe.bin ? "binaria" : "", recipe.git ? "fuente" : ""].filter(Boolean).join(", ") || "—"}</b></div>
        <div class="fact"><span>Arquitecturas</span><b>${(recipe.architectures ?? ["intel"]).map((architecture) => architecture === "intel" ? "Intel" : "Apple Silicon").join(", ")}</b></div>
        <div class="fact"><span>Actualizada</span><b>${relativeTime(recipe.updated_at)}</b></div>
      </div>
      <div class="readme">${renderMarkdown(recipe.readme)}</div>
    </div>
  `;

  const comments = `
    <div class="recipe-pane">
      <div class="comments" id="comments-list">
        ${
          state.commentsLoading
            ? '<p class="muted">Cargando comentarios…</p>'
            : state.comments.length
              ? state.comments
                  .map((comment) => {
                    const canDelete =
                      state.user && (state.isAdmin || comment.user_id === state.user.id);
                    return `
                      <div class="comment">
                        <span class="avatar">${escapeHtml(initials(comment.handle))}</span>
                        <div class="body">
                          <div class="who">
                            <b>${escapeHtml(comment.handle)}</b>
                            <span>${relativeTime(comment.created_at)}</span>
                            ${canDelete ? `<button class="icon-btn" type="button" data-action="delete-comment" data-id="${escapeHtml(comment.id)}" title="Borrar">×</button>` : ""}
                          </div>
                          <p>${escapeHtml(comment.body)}</p>
                        </div>
                      </div>
                    `;
                  })
                  .join("")
              : '<p class="muted">Todavía no hay comentarios. Sé el primero.</p>'
        }
      </div>
      ${
        state.user
          ? `<form class="comment-form" data-action="comment-form" data-id="${escapeHtml(recipe.id)}" style="margin-top:16px">
              <textarea id="comment-input" placeholder="Escribe un comentario…" maxlength="2000"></textarea>
              <div class="row">
                <span class="muted">Público, visible para todo el mundo.</span>
                <button class="btn btn-primary btn-sm" type="submit">Comentar</button>
              </div>
            </form>`
          : `<div class="empty compact" style="margin-top:14px;border:1px dashed var(--border-strong)"><p>Entra con tu cuenta para comentar.</p><button class="btn btn-secondary btn-sm" type="button" data-action="login">Entrar</button></div>`
      }
    </div>
  `;

  body.innerHTML = `
    <div class="recipe-view">
      <div class="recipe-hero">
        <div class="pkg-icon lg">${icon}</div>
        <div class="titles">
          <h2>${escapeHtml(recipe.name)}</h2>
          <p class="sub">
            ${recipe.creator ? `<span>Por ${escapeHtml(recipe.creator)}</span><span class="sep">·</span>` : ""}
            ${recipe.owner_handle ? `<span>Mantenida por ${escapeHtml(recipe.owner_handle)}</span><span class="sep">·</span>` : ""}
            <span>${escapeHtml(recipe.id)}</span>
            ${recipe.homepage ? `<span class="sep">·</span><a href="${safeUrl(recipe.homepage)}" target="_blank" rel="noreferrer noopener">Sitio web ↗</a>` : ""}
            ${recipe.github ? `<span class="sep">·</span><a href="${safeUrl(recipe.github)}" target="_blank" rel="noreferrer noopener">Repositorio ↗</a>` : ""}
            ${recipe.forge && recipe.forge !== recipe.github ? `<span class="sep">·</span><a href="${safeUrl(recipe.forge)}" target="_blank" rel="noreferrer noopener">Releases ↗</a>` : ""}
          </p>
        </div>
        <button class="fav-btn${favorite ? " is-on" : ""}" type="button" data-action="favorite" data-id="${escapeHtml(recipe.id)}" aria-label="Favorito" title="Favorito" style="margin-left:auto">${favorite ? "♥" : "♡"}</button>
        <button class="icon-btn close" type="button" data-close="recipe-dialog" aria-label="Cerrar">×</button>
      </div>

      <div class="recipe-actions">
        ${target}
        <span class="spacer"></span>
        ${actions.join("")}
        ${
          recipe.owner_id === state.user?.id || state.isAdmin
            ? `<button class="btn btn-ghost" type="button" data-action="edit" data-id="${escapeHtml(recipe.id)}">Editar</button>`
            : ""
        }
      </div>

      ${latestJob ? `<section class="recipe-job" aria-label="Progreso de instalación">
        <div class="row"><b>${escapeHtml(actionLabel(latestJob.action))} · ${escapeHtml(stageLabel(latestJob.stage))}</b><span>${latestJob.status === "done" ? "100%" : `${Math.round(latestJob.progress * 100)}%`}</span></div>
        ${progressBar(latestJob.progress, latestJob.status)}
        ${latestJob.message ? `<p class="muted">${escapeHtml(latestJob.message)}</p>` : ""}
        <details class="job-log" ${latestJob.status === "queued" || latestJob.status === "running" ? "open" : ""}>
          <summary>Ver logs del progreso (${(latestJob.log ?? []).length})</summary>
          <pre>${escapeHtml((latestJob.log ?? []).join("\n") || "Esperando salida del proceso…")}</pre>
        </details>
      </section>` : ""}

      <div class="recipe-tabs">
        <button class="${state.dialogTab === "about" ? "is-active" : ""}" type="button" data-action="tab" data-tab="about">Acerca de</button>
        <button class="${state.dialogTab === "comments" ? "is-active" : ""}" type="button" data-action="tab" data-tab="comments">Comentarios · ${recipe.comment_count}</button>
      </div>
      ${state.dialogTab === "about" ? about : comments}
    </div>
  `;
}

// ------------------------------------------------------------------ //
// Commands
// ------------------------------------------------------------------ //

function requireAuth(): boolean {
  if (state.user) return true;
  openAuth("login");
  return false;
}

async function dispatch(action: string, recipe: Recipe, variant?: string): Promise<void> {
  const agent = activeAgent();
  if (!agent) {
    toast("Conecta Homeintosh en tu Mac para poder instalar.", "error");
    return;
  }
  if (!agent.online) {
    toast(`${agent.name} está desconectada.`, "error");
    return;
  }
  try {
    const endpoint = action === "update" ? "update" : action === "uninstall" ? "uninstall" : "install";
    await localApi(`/api/${endpoint}`, {
      method: "POST",
      body: JSON.stringify({ id: recipe.id, name: recipe.name, variant, recipe: recipe.md }),
    });
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  }
}

async function toggleFavorite(recipeId: string): Promise<void> {
  if (!requireAuth()) return;
  const recipe = state.recipes.find((item) => item.id === recipeId);
  if (!recipe) return;
  const favorite = !state.favorites.has(recipeId);
  if (favorite) state.favorites.add(recipeId);
  else state.favorites.delete(recipeId);
  recipe.favorite_count = Math.max(0, recipe.favorite_count + (favorite ? 1 : -1));
  renderAll();
  if (state.selectedId === recipeId) renderRecipeDialog();
  try {
    await api("/api/favorites", {
      method: "POST",
      body: JSON.stringify({ recipe_id: recipeId, favorite }),
    });
  } catch (error) {
    if (favorite) state.favorites.delete(recipeId);
    else state.favorites.add(recipeId);
    recipe.favorite_count = Math.max(0, recipe.favorite_count + (favorite ? -1 : 1));
    renderAll();
    toast(error instanceof Error ? error.message : String(error), "error");
  }
}

async function postComment(recipeId: string, text: string): Promise<void> {
  if (!requireAuth()) return;
  const body = text.trim();
  if (!body) return;
  try {
    await api("/api/comments", {
      method: "POST",
      body: JSON.stringify({ recipe_id: recipeId, body }),
    });
    const recipe = state.recipes.find((item) => item.id === recipeId);
    if (recipe) recipe.comment_count += 1;
    state.commentsLoading = true;
    renderRecipeDialog();
    await loadComments(recipeId);
    renderAll();
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  }
}

async function deleteComment(commentId: string): Promise<void> {
  const recipe = currentRecipe();
  try {
    await api(`/api/comments/${encodeURIComponent(commentId)}`, { method: "DELETE" });
    if (recipe) {
      recipe.comment_count = Math.max(0, recipe.comment_count - 1);
      await loadComments(recipe.id);
      renderAll();
    }
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  }
}

// ------------------------------------------------------------------ //
// Auth
// ------------------------------------------------------------------ //

function setToken(token: string): void {
  state.token = token;
  if (token) localStorage.setItem(TOKEN_KEY, token);
  else localStorage.removeItem(TOKEN_KEY);
}

function openAuth(mode: "login" | "signup"): void {
  state.authMode = mode;
  const dialog = el<HTMLDialogElement>("auth-dialog");
  const error = el("auth-error");
  error.hidden = true;
  el<HTMLFormElement>("auth-form").reset();
  applyAuthMode();
  if (!dialog.open) dialog.showModal();
}

function applyAuthMode(): void {
  const signup = state.authMode === "signup";
  el("auth-title").textContent = signup ? "Crear cuenta" : "Entrar";
  el("auth-subtitle").textContent = signup
    ? "Solo necesitas un email y un nombre de usuario."
    : "Guarda favoritos, comenta y publica tus recetas.";
  el("auth-submit").textContent = signup ? "Crear cuenta" : "Entrar";
  el<HTMLInputElement>("auth-handle-field").hidden = !signup;
  el<HTMLInputElement>("auth-handle").required = signup;
  el<HTMLInputElement>("auth-password").autocomplete = signup ? "new-password" : "current-password";
  el("auth-note").textContent = signup
    ? "Las cuentas son gratuitas. Tu email no se muestra públicamente."
    : "¿No tienes cuenta? Cambia a «Crear cuenta».";
  document.querySelectorAll<HTMLElement>("[data-auth-mode]").forEach((button) => {
    button.classList.toggle("is-active", button.dataset.authMode === state.authMode);
  });
}

async function submitAuth(event: Event): Promise<void> {
  event.preventDefault();
  const error = el("auth-error");
  error.hidden = true;
  const submit = el<HTMLButtonElement>("auth-submit");
  submit.disabled = true;
  const email = el<HTMLInputElement>("auth-email").value.trim();
  const password = el<HTMLInputElement>("auth-password").value;
  const handle = el<HTMLInputElement>("auth-handle").value.trim();
  try {
    const result =
      state.authMode === "signup"
        ? await api<{ token: string; user: User }>("/api/signup", {
            method: "POST",
            body: JSON.stringify({ email, handle, password }),
          })
        : await api<{ token: string; user: User }>("/api/login", {
            method: "POST",
            body: JSON.stringify({ email, password }),
          });
    setToken(result.token);
    state.user = result.user;
    el<HTMLDialogElement>("auth-dialog").close();
    await loadSession();
    connectWS();
    renderAll();
    toast(`Hola, ${result.user.handle}.`, "success", "Sesión iniciada");
    if (state.pendingPublish) {
      state.pendingPublish = false;
      setView("publish");
    }
  } catch (caught) {
    error.textContent = caught instanceof Error ? caught.message : String(caught);
    error.hidden = false;
  } finally {
    submit.disabled = false;
  }
}

async function logout(): Promise<void> {
  try {
    await api("/api/logout", { method: "POST" });
  } catch {
    // session already gone
  }
  setToken("");
  state.user = null;
  state.isAdmin = false;
  state.favorites.clear();
  disconnectWS();
  await loadAgents();
  connectWS();
  renderAll();
  toast("Has cerrado la sesión.", "info");
}

// ------------------------------------------------------------------ //
// Data loading
// ------------------------------------------------------------------ //

async function loadRecipes(): Promise<void> {
  const response = await api<{ recipes: Recipe[] }>("/api/recipes");
  state.recipes = response.recipes;
}

async function loadAgents(): Promise<void> {
  try {
    const [status, installed, jobs] = await Promise.all([
      localApi<{ version: string; installed: number; cloud?: { connected: boolean } }>("/api/status"),
      localApi<{ installed: AgentInstalled[]; active: Job[] }>("/api/installed"),
      localApi<{ jobs: Job[] }>("/api/jobs"),
    ]);
    state.agents = [{
      id: "local",
      name: "Este Mac",
      platform: "darwin",
      arch: "x86_64",
      daemon: status.version,
      installed: installed.installed,
      recipes: 0,
      last_seen: Date.now() / 1000,
      online: true,
    }];
    state.localDaemonOnline = true;
    state.activeAgentId = "local";
    state.jobs.clear();
    for (const job of jobs.jobs) state.jobs.set(job.id, job);
    for (const job of installed.active) state.jobs.set(job.id, job);
  } catch {
    state.agents = [];
    state.jobs.clear();
    state.localDaemonOnline = false;
    state.dockerReady = null;
    state.activeAgentId = "";
  }
}

function startLocalSync(): void {
  const snapshot = () => JSON.stringify({
    agents: state.agents,
    online: state.localDaemonOnline,
    jobs: [...state.jobs.values()].map((job) => [job.id, job.status, job.progress, job.stage, job.log.length, job.log[job.log.length - 1], job.message]),
  });
  window.setInterval(() => {
    if (state.localSyncInFlight || document.visibilityState === "hidden") return;
    state.localSyncInFlight = true;
    const before = snapshot();
    loadAgents()
      .then(() => {
        const after = snapshot();
        if (before !== after) {
          renderAll();
          if (state.selectedId) renderRecipeDialog();
        }
      })
      .catch(() => undefined)
      .finally(() => { state.localSyncInFlight = false; });
  }, 1800);
}

async function loadSession(): Promise<void> {
  if (!state.token) {
    state.user = null;
    state.isAdmin = false;
    state.favorites.clear();
    await loadAgents();
    return;
  }
  try {
    const response = await api<{ user: User; favorites: string[]; isAdmin: boolean }>("/api/me");
    state.user = response.user;
    state.isAdmin = response.isAdmin;
    state.favorites = new Set(response.favorites);
    await loadAgents();
  } catch {
    setToken("");
    state.user = null;
    state.isAdmin = false;
    state.favorites.clear();
    await loadAgents();
  }
}

// ------------------------------------------------------------------ //
// WebSocket
// ------------------------------------------------------------------ //

function connectWS(): void {
  disconnectWS();
  const url = `${LOCAL_API.replace(/^http:/, "ws:")}/api/events`;
  let socket: WebSocket;
  try {
    socket = new WebSocket(url);
  } catch {
    scheduleWSReconnect();
    return;
  }
  state.ws = socket;

  socket.addEventListener("message", (event) => {
    if (typeof event.data !== "string") return;
    let message: Record<string, unknown>;
    try {
      message = JSON.parse(event.data) as Record<string, unknown>;
    } catch {
      return;
    }
    handleLocalMessage(message);
  });

  socket.addEventListener("close", () => {
    if (state.ws === socket) {
      state.ws = null;
      scheduleWSReconnect();
    }
  });

  socket.addEventListener("error", () => {
    socket.close();
  });
}

function scheduleWSReconnect(): void {
  if (state.wsRetry !== null) return;
  state.wsRetry = window.setTimeout(() => {
    state.wsRetry = null;
    if (!state.ws) connectWS();
    loadAgents().then(scheduleRender).catch(() => undefined);
  }, 3200);
}

function disconnectWS(): void {
  if (state.wsRetry !== null) {
    window.clearTimeout(state.wsRetry);
    state.wsRetry = null;
  }
  if (state.ws) {
    const socket = state.ws;
    state.ws = null;
    try {
      socket.close();
    } catch {
      // already closed
    }
  }
}

function handleLocalMessage(message: Record<string, unknown>): void {
  const type = String(message.type ?? "");

  if (type === "installed" && Array.isArray(message.installed)) {
    const agent = state.agents.find((item) => item.id === "local");
    if (agent) agent.installed = message.installed as AgentInstalled[];
    scheduleRender();
    return;
  }

  if (type === "job" && message.job && typeof message.job === "object") {
    const job = message.job as Job;
    state.jobs.set(job.id, job);
    if (state.selectedId === job.recipe_id) renderRecipeDialog();
    if (job.status === "done" || job.status === "failed") {
      window.setTimeout(() => {
        loadAgents()
          .then(() => {
            scheduleRender();
            if (state.selectedId) renderRecipeDialog();
          })
          .catch(() => undefined);
      }, 500);
    }
    scheduleRender();
    return;
  }

  if (type === "ack") {
    if (message.ok === false) {
      toast(String(message.error ?? "El comando no se pudo ejecutar."), "error");
    }
    return;
  }
}

// ------------------------------------------------------------------ //
// Views & binding
// ------------------------------------------------------------------ //

function setView(view: View): void {
  if ((view === "publish" || view === "favorites") && !state.user) {
    state.pendingPublish = view === "publish";
    openAuth("login");
    return;
  }
  state.view = view;
  document.querySelectorAll<HTMLElement>(".view").forEach((section) => {
    section.hidden = section.id !== `view-${view}`;
  });
  document.querySelectorAll<HTMLElement>(".tab").forEach((tab) => {
    tab.classList.toggle("is-active", tab.dataset.view === view);
  });
  if (view === "activity" && state.user) {
    loadAgents().then(scheduleRender).catch(() => undefined);
  }
  if (view === "docker") void checkDocker();
}

function bind(): void {
  document.querySelectorAll<HTMLElement>(".tab").forEach((tab) => {
    tab.addEventListener("click", () => {
      const view = tab.dataset.view as View | undefined;
      if (view) setView(view);
    });
  });

  el("account").addEventListener("click", (event) => {
    const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action]");
    if (!target) return;
    if (target.dataset.action === "login") openAuth("login");
    if (target.dataset.action === "signup") openAuth("signup");
    if (target.dataset.action === "logout") logout();
  });

  el("local-device-status").addEventListener("click", () => {
    if (state.localDaemonOnline) return;
    toast(
      "Abre Homeintosh en este Mac. La página se conecta automáticamente al daemon local.",
      "info",
      "Conectar una Mac",
    );
  });
  el("docker-action").addEventListener("click", () => void checkDocker());

  const search = el<HTMLInputElement>("search-input");
  search.addEventListener("input", () => {
    state.search = search.value;
    scheduleRender();
  });

  el("filters").addEventListener("click", (event) => {
    const button = (event.target as HTMLElement).closest<HTMLElement>("[data-filter]");
    if (!button) return;
    const filter = button.dataset.filter;
    if (filter === "all") {
      state.filters.clear();
    } else if (filter === "app" || filter === "bin" || filter === "git" || filter === "installed") {
      if (state.filters.has(filter)) state.filters.delete(filter);
      else state.filters.add(filter);
    }
    document.querySelectorAll<HTMLElement>("#filters [data-filter]").forEach((item) => {
      const active = item.dataset.filter === "all"
        ? state.filters.size === 0
        : state.filters.has(item.dataset.filter as Filter);
      item.classList.toggle("is-active", active);
      item.setAttribute("aria-pressed", String(active));
    });
    renderRecipes();
  });

  el("architecture-filters").addEventListener("click", (event) => {
    const button = (event.target as HTMLElement).closest<HTMLButtonElement>("[data-architecture-filter]");
    if (!button) return;
    const architecture = button.dataset.architectureFilter as Architecture;
    if (state.architectureFilters.has(architecture)) state.architectureFilters.delete(architecture);
    else state.architectureFilters.add(architecture);
    button.classList.toggle("is-active", state.architectureFilters.has(architecture));
    button.setAttribute("aria-pressed", String(state.architectureFilters.has(architecture)));
    renderRecipes();
  });

  for (const grid of [el("recipe-grid"), el("favorites-grid")]) {
    grid.addEventListener("click", (event) => onCardClick(event));
    grid.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") {
        const target = event.target as HTMLElement;
        if (target.classList.contains("card")) {
          event.preventDefault();
          openRecipe(target.dataset.recipe ?? "");
        }
      }
    });
  }

  el("recipe-body").addEventListener("click", (event) => onDialogClick(event));
  el("recipe-body").addEventListener("submit", (event) => {
    const form = (event.target as HTMLElement).closest<HTMLFormElement>("[data-action='comment-form']");
    if (!form) return;
    event.preventDefault();
    const input = form.querySelector<HTMLTextAreaElement>("#comment-input");
    const recipeId = form.dataset.id ?? "";
    if (input && recipeId) {
      const text = input.value;
      input.value = "";
      void postComment(recipeId, text);
    }
  });

  el("auth-form").addEventListener("submit", (event) => void submitAuth(event));
  document.querySelectorAll<HTMLElement>("[data-auth-mode]").forEach((button) => {
    button.addEventListener("click", () => {
      state.authMode = button.dataset.authMode === "signup" ? "signup" : "login";
      applyAuthMode();
    });
  });

  el("publish-form").addEventListener("submit", (event) => void submitPublish(event));
  el("import-btn").addEventListener("click", () => void importRecipe());
  el("publish-reset").addEventListener("click", () => resetPublishForm());
  el("publish-cancel-edit").addEventListener("click", () => resetPublishForm());
  el("f-icon").addEventListener("change", (event) => void readIcon(event));

  el("my-recipes").addEventListener("click", (event) => {
    const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action]");
    if (!target) return;
    const id = target.dataset.id ?? "";
    if (target.dataset.action === "edit") startEdit(id);
    if (target.dataset.action === "delete-recipe") void deleteRecipe(id);
  });

  el("refresh-agents").addEventListener("click", () => {
    loadAgents()
      .then(() => {
        renderAll();
        toast("Estado de este Mac actualizado.", "success");
      })
      .catch((error: unknown) =>
        toast(error instanceof Error ? error.message : String(error), "error"),
      );
  });

  document.querySelectorAll<HTMLElement>("[data-close]").forEach((button) => {
    button.addEventListener("click", () => {
      const id = button.dataset.close;
      if (!id) return;
      const dialog = document.getElementById(id) as HTMLDialogElement | null;
      dialog?.close();
    });
  });

  for (const id of ["recipe-dialog", "auth-dialog"]) {
    const dialog = el<HTMLDialogElement>(id);
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog) dialog.close();
    });
  }

  // Delegated "go to publish" inside the empty state.
  document.addEventListener("click", (event) => {
    const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action='go-publish']");
    if (target) setView("publish");
  });
}

function onCardClick(event: Event): void {
  const target = (event.target as HTMLElement);
  const action = target.closest<HTMLElement>("[data-action]");
  if (action) {
    event.stopPropagation();
    handleAction(action);
    return;
  }
  const card = target.closest<HTMLElement>("[data-recipe]");
  if (card) openRecipe(card.dataset.recipe ?? "");
}

function onDialogClick(event: Event): void {
  const target = (event.target as HTMLElement).closest<HTMLElement>("[data-action]");
  if (!target) return;
  const action = target.dataset.action ?? "";
  if (action === "tab") {
    state.dialogTab = target.dataset.tab === "comments" ? "comments" : "about";
    renderRecipeDialog();
    return;
  }
  if (action === "login") {
    openAuth("login");
    return;
  }
  if (action === "delete-comment") {
    void deleteComment(target.dataset.id ?? "");
    return;
  }
  handleAction(target);
}

function handleAction(target: HTMLElement): void {
  const action = target.dataset.action ?? "";
  const id = target.dataset.id ?? "";
  const recipe = state.recipes.find((item) => item.id === id);
  if (action === "favorite") {
    void toggleFavorite(id);
    return;
  }
  if (!recipe) return;
  if (action === "install") {
    const fallback = recipe.app ? "app" : recipe.bin ? "bin" : "git";
    void dispatch("install", recipe, target.dataset.variant ?? fallback);
    return;
  }
  if (action === "update") {
    const record = installedRecord(recipe.id);
    const fallback = recipe.app ? "app" : recipe.bin ? "bin" : "git";
    void dispatch("update", recipe, record?.variant ?? target.dataset.variant ?? fallback);
    return;
  }
  if (action === "uninstall") {
    void dispatch("uninstall", recipe);
    return;
  }
  if (action === "edit") {
    startEdit(recipe.id);
    el<HTMLDialogElement>("recipe-dialog").close();
  }
}

// ------------------------------------------------------------------ //
// Publish
// ------------------------------------------------------------------ //

function setPublishStatus(message: string): void {
  el("publish-status").textContent = message;
}

function setIcon(dataUrl: string): void {
  state.iconData = dataUrl;
  const preview = el("icon-preview");
  if (dataUrl) {
    preview.innerHTML = `<img src="${dataUrl}" alt="" />`;
  } else {
    preview.textContent = "PNG";
  }
}

async function readIcon(event: Event): Promise<void> {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0];
  if (!file) return;
  if (file.type !== "image/png") {
    toast("El icono debe ser un PNG.", "error");
    input.value = "";
    return;
  }
  if (file.size > 512 * 1024) {
    toast("El icono supera los 512 KB.", "error");
    input.value = "";
    return;
  }
  const reader = new FileReader();
  reader.addEventListener("load", () => {
    if (typeof reader.result === "string") setIcon(reader.result);
  });
  reader.readAsDataURL(file);
}

function valueOf(id: string): string {
  return el<HTMLInputElement | HTMLTextAreaElement>(id).value.trim();
}

function resetPublishForm(): void {
  el<HTMLFormElement>("publish-form").reset();
  state.editingId = null;
  state.importGithub = "";
  setIcon("");
  el("import-hint").hidden = true;
  el("publish-title").textContent = "Publicar una receta";
  el("publish-submit").textContent = "Publicar receta";
  el("publish-cancel-edit").hidden = true;
  setPublishStatus("");
}

function fillPublishForm(recipe: Recipe): void {
  el<HTMLInputElement>("f-id").value = recipe.id;
  el<HTMLInputElement>("f-name").value = recipe.name;
  el<HTMLInputElement>("f-version").value = frontmatterScalar(recipe.md, "version") || recipe.version;
  el<HTMLInputElement>("f-creator").value = recipe.creator;
  el<HTMLInputElement>("f-description").value = recipe.description;
  el<HTMLInputElement>("f-homepage").value = recipe.homepage ?? "";
  el<HTMLInputElement>("f-license").value = recipe.license ?? "";
  el<HTMLInputElement>("f-forge-url").value = recipe.forge ?? recipe.github ?? "";
  el<HTMLInputElement>("f-apple-silicon").checked = (recipe.architectures ?? ["intel"]).includes("apple-silicon");
  el<HTMLInputElement>("f-tags").value = recipe.tags.join(", ");
  el<HTMLInputElement>("f-bin-url").value = recipe.bin?.url ?? "";
  el<HTMLInputElement>("f-app-url").value = recipe.app?.url ?? "";
  el<HTMLInputElement>("f-app-bundle").value = recipe.app?.bundle ?? "";
  el<HTMLInputElement>("f-git-url").value = recipe.git?.url ?? "";
  el<HTMLInputElement>("f-git-rev").value = recipe.git?.rev ?? "";
  el<HTMLTextAreaElement>("f-git-commands").value = recipe.git?.commands ?? "";
  el<HTMLTextAreaElement>("f-postinstall").value = (recipe.postinstall ?? []).join("\n");
  el<HTMLTextAreaElement>("f-readme").value = recipe.readme;
  state.importGithub = recipe.github ?? "";
  setIcon("");
  const preview = el("icon-preview");
  if (recipe.has_icon) {
    preview.innerHTML = `<img src="${iconUrl(recipe)}" alt="" />`;
  }
}

function frontmatterScalar(markdown: string, key: string): string {
  const match = markdown.match(new RegExp(`^${key}:\\s*(.*?)\\s*$`, "m"));
  if (!match) return "";
  const value = match[1];
  return value.length >= 2 && ((value.startsWith("\"") && value.endsWith("\"")) || (value.startsWith("'") && value.endsWith("'")))
    ? value.slice(1, -1)
    : value;
}

function startEdit(id: string): void {
  const recipe = state.recipes.find((item) => item.id === id);
  if (!recipe) return;
  state.editingId = id;
  fillPublishForm(recipe);
  el("publish-title").textContent = `Editar ${recipe.name}`;
  el("publish-submit").textContent = "Guardar cambios";
  el("publish-cancel-edit").hidden = false;
  setPublishStatus("");
  setView("publish");
  window.scrollTo({ top: 0, behavior: "smooth" });
}

async function deleteRecipe(id: string): Promise<void> {
  const recipe = state.recipes.find((item) => item.id === id);
  if (!recipe) return;
  if (!window.confirm(`¿Retirar «${recipe.name}» del catálogo?`)) return;
  try {
    await api(`/api/recipes/${encodeURIComponent(id)}`, { method: "DELETE" });
    if (state.editingId === id) resetPublishForm();
    if (state.selectedId === id) el<HTMLDialogElement>("recipe-dialog").close();
    await loadRecipes();
    renderAll();
    toast("Receta retirada.", "success");
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  }
}

async function importRecipe(): Promise<void> {
  if (!requireAuth()) return;
  const url = el<HTMLInputElement>("import-url").value.trim();
  if (!url) {
    toast("Pega el enlace de un repositorio de GitHub, GitLab o Codeberg.", "error");
    return;
  }
  const button = el<HTMLButtonElement>("import-btn");
  button.disabled = true;
  button.textContent = "Importando…";
  const hint = el("import-hint");
  hint.hidden = true;
  try {
    const response = await api<{ draft: Draft }>("/api/import", {
      method: "POST",
      body: JSON.stringify({ url }),
    });
    const draft = response.draft;
    el<HTMLInputElement>("f-id").value = draft.id;
    el<HTMLInputElement>("f-name").value = draft.name;
    el<HTMLInputElement>("f-version").value = draft.version;
    el<HTMLInputElement>("f-creator").value = draft.creator;
    el<HTMLInputElement>("f-description").value = draft.description;
    el<HTMLInputElement>("f-homepage").value = draft.homepage;
    el<HTMLInputElement>("f-license").value = draft.license;
    el<HTMLInputElement>("f-forge-url").value = draft.forge_url;
    el<HTMLInputElement>("f-apple-silicon").checked = draft.architectures.includes("apple-silicon");
    el<HTMLInputElement>("f-tags").value = draft.tags.join(", ");
    el<HTMLInputElement>("f-bin-url").value = draft.bin_url;
    el<HTMLInputElement>("f-app-url").value = draft.app_url;
    el<HTMLInputElement>("f-app-bundle").value = draft.app_bundle;
    el<HTMLInputElement>("f-git-url").value = draft.git_url;
    el<HTMLInputElement>("f-git-rev").value = draft.git_rev;
    el<HTMLTextAreaElement>("f-git-commands").value = draft.git_commands;
    el<HTMLTextAreaElement>("f-postinstall").value = draft.postinstall;
    el<HTMLTextAreaElement>("f-readme").value = draft.readme;
    state.importGithub = draft.github_url;
    if (draft.icon_data_url) {
      setIcon(draft.icon_data_url);
    } else {
      setIcon("");
    }
    if (draft.warnings.length) {
      hint.textContent = draft.warnings.join(" · ");
      hint.hidden = false;
    }
    toast("Repositorio importado. Revisa los datos y publica.", "success");
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  } finally {
    button.disabled = false;
    button.textContent = "Importar";
  }
}

async function submitPublish(event: Event): Promise<void> {
  event.preventDefault();
  if (!requireAuth()) return;
  const submit = el<HTMLButtonElement>("publish-submit");
  const id = valueOf("f-id");
  const name = valueOf("f-name");
  const binUrl = valueOf("f-bin-url");
  const appUrl = valueOf("f-app-url");
  const gitUrl = valueOf("f-git-url");
  const gitCommands = valueOf("f-git-commands");
  if (!id && !name) {
    toast("La receta necesita un nombre o un identificador.", "error");
    return;
  }
  if (!binUrl && !appUrl && !gitUrl) {
    toast("Añade un enlace binario, una app o un repositorio git.", "error");
    return;
  }
  if (gitUrl && !gitCommands) {
    toast("La variante git necesita al menos un comando.", "error");
    return;
  }
  const body = {
    id: id || name,
    name: name || id,
    version: valueOf("f-version") || "0.0.0",
    creator: valueOf("f-creator"),
    description: valueOf("f-description"),
    homepage: valueOf("f-homepage") || undefined,
    license: valueOf("f-license") || undefined,
    tags: valueOf("f-tags")
      .split(",")
      .map((tag) => tag.trim())
      .filter(Boolean),
    architectures: ["intel", ...(el<HTMLInputElement>("f-apple-silicon").checked ? ["apple-silicon"] : [])],
    readme: valueOf("f-readme"),
    github_url: state.importGithub || undefined,
    forge_url: valueOf("f-forge-url") || undefined,
    icon_data_url: state.iconData || undefined,
    bin_url: binUrl || undefined,
    app_url: appUrl || undefined,
    app_bundle: valueOf("f-app-bundle") || undefined,
    git_url: gitUrl || undefined,
    git_rev: valueOf("f-git-rev") || undefined,
    git_commands: gitCommands || undefined,
    postinstall: valueOf("f-postinstall") || undefined,
  };

  submit.disabled = true;
  setPublishStatus("Guardando…");
  try {
    if (state.editingId) {
      await api(`/api/recipes/${encodeURIComponent(state.editingId)}`, {
        method: "PUT",
        body: JSON.stringify(body),
      });
      toast("Receta actualizada.", "success");
    } else {
      await api("/api/recipes", { method: "POST", body: JSON.stringify(body) });
      toast("Receta publicada.", "success");
    }
    await loadRecipes();
    resetPublishForm();
    setView("discover");
    renderAll();
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
    setPublishStatus("");
  } finally {
    submit.disabled = false;
  }
}

// ------------------------------------------------------------------ //
// Boot
// ------------------------------------------------------------------ //

async function boot(): Promise<void> {
  bind();
  try {
    await loadRecipes();
  } catch (error) {
    toast(error instanceof Error ? error.message : String(error), "error");
  }
  if (state.token) {
    await loadSession();
  }
  await loadAgents();
  connectWS();
  renderAll();
  startLocalSync();
  state.bootDone = true;
}

void boot();
