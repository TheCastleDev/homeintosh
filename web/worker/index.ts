import { DurableObject } from "cloudflare:workers";

export interface Env {
  ASSETS: Fetcher;
  REGISTRY: DurableObjectNamespace<Registry>;
  HUB: DurableObjectNamespace<Hub>;
  AGENT_TOKEN: string;
  DASHBOARD_TOKEN: string;
  GITHUB_TOKEN?: string;
  PUBLIC_ORIGIN?: string;
}

interface RecipeRecord {
  id: string;
  name: string;
  version: string;
  creator: string;
  description: string;
  homepage: string | null;
  license: string | null;
  tags: string[];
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
  app: { url: string } | null;
}

interface UserPublic {
  id: string;
  email: string;
  handle: string;
  created_at: number;
}

interface AgentMeta {
  id: string;
  name: string;
  platform: string;
  arch: string;
  daemon: string;
  installed: Array<{ id: string; version: string; variant: string }>;
  recipes?: number;
  last_seen: number;
}

interface CommentRecord {
  id: string;
  recipe_id: string;
  user_id: string;
  handle: string;
  body: string;
  created_at: number;
}

interface PublishBody {
  id: string;
  name: string;
  version: string;
  creator: string;
  description: string;
  homepage?: string;
  license?: string;
  tags?: string[];
  readme?: string;
  github_url?: string;
  icon_data_url?: string;
  bin_url?: string;
  git_url?: string;
  git_rev?: string;
  git_commands?: string;
  app_url?: string;
  // Legacy fields accepted from older clients.
  bin_sha256?: string;
  bin_binary?: string;
  git_build?: string;
  git_binary?: string;
}

const JSON_HEADERS = { "content-type": "application/json; charset=utf-8" };
const PUBLIC_HEADERS = {
  "access-control-allow-origin": "*",
  "cache-control": "public, max-age=60",
};
const SESSION_TTL = 60 * 60 * 24 * 30;
const ADMIN: UserPublic = { id: "admin", email: "", handle: "admin", created_at: 0 };

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname.startsWith("/api/")) {
      try {
        return await handleApi(request, env, url);
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        console.error("api error", url.pathname, message);
        return json({ error: message }, 500);
      }
    }
    return env.ASSETS.fetch(request);
  },
} satisfies ExportedHandler<Env>;

async function handleApi(request: Request, env: Env, url: URL): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET,POST,PUT,PATCH,DELETE,OPTIONS",
        "access-control-allow-headers": "authorization,content-type",
      },
    });
  }

  const path = url.pathname;
  const method = request.method;
  const registry = env.REGISTRY.getByName("registry");
  const hub = env.HUB.getByName("main");

  if (path === "/api/health") {
    return json({ ok: true, service: "homeintosh-hub", version: "0.2.0" });
  }

  if (path === "/api/auth" && method === "GET") {
    return json({ ok: isAdmin(request, env, url) });
  }

  /* ---------------------------------------------------------------- */
  /* Accounts                                                          */
  /* ---------------------------------------------------------------- */

  if (path === "/api/signup" && method === "POST") {
    const body = (await request.json()) as { email?: string; handle?: string; password?: string };
    const email = String(body.email ?? "").trim().toLowerCase();
    const handle = String(body.handle ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return json({ error: "email no válido" }, 400);
    if (!/^[a-z0-9][a-z0-9_-]{2,23}$/.test(handle)) {
      return json({ error: "usuario: 3-24 caracteres, letras, números, - o _" }, 400);
    }
    if (password.length < 8) return json({ error: "la contraseña necesita 8 caracteres" }, 400);
    try {
      const user = await registry.createUser(email, handle, password);
      const token = await registry.createSession(user.id);
      return json({ token, user }, 201);
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error);
      if (/UNIQUE/i.test(message)) return json({ error: "ese email o usuario ya existe" }, 409);
      throw error;
    }
  }

  if (path === "/api/login" && method === "POST") {
    const body = (await request.json()) as { email?: string; password?: string };
    const email = String(body.email ?? "").trim().toLowerCase();
    const password = String(body.password ?? "");
    const user = await registry.verifyLogin(email, password);
    if (!user) return json({ error: "email o contraseña incorrectos" }, 401);
    const token = await registry.createSession(user.id);
    return json({ token, user });
  }

  if (path === "/api/logout" && method === "POST") {
    const token = tokenFrom(request, url);
    if (token) await registry.deleteSession(token);
    return json({ ok: true });
  }

  if (path === "/api/me" && method === "GET") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    if (user.id === "admin") return json({ user, favorites: [], isAdmin: true });
    return json({ user, favorites: await registry.favorites(user.id), isAdmin: false });
  }

  /* ---------------------------------------------------------------- */
  /* Agents and live hub                                               */
  /* ---------------------------------------------------------------- */

  if (path === "/api/agent" && method === "GET") {
    if (!env.AGENT_TOKEN) return json({ error: "AGENT_TOKEN is not configured" }, 503);
    const token = url.searchParams.get("token") ?? "";
    if (!safeEqual(token, env.AGENT_TOKEN)) return json({ error: "invalid agent token" }, 401);
    const agentId = slug(url.searchParams.get("agent") || "mac");
    const name = url.searchParams.get("name") || agentId;
    const target = new URL(request.url);
    target.pathname = "/ws";
    target.search = `?role=agent&agentId=${encodeURIComponent(agentId)}&name=${encodeURIComponent(name)}`;
    return hub.fetch(new Request(target.toString(), request));
  }

  if (path === "/api/hub/ws" && method === "GET") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const target = new URL(request.url);
    target.pathname = "/ws";
    target.search = "?role=browser";
    return hub.fetch(new Request(target.toString(), request));
  }

  if (path === "/api/agents" && method === "GET") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    return json({ agents: await hub.agents() });
  }

  if (path === "/api/command" && method === "POST") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const body = (await request.json()) as {
      agentId?: string;
      action?: string;
      payload?: { id?: string; variant?: string; name?: string };
    };
    const agentId = body.agentId;
    const action = body.action;
    if (!agentId || !action) return json({ error: "agentId and action are required" }, 400);
    if (!["install", "update", "uninstall", "refresh"].includes(action)) {
      return json({ error: `unsupported action ${action}` }, 400);
    }
    const payload = body.payload ?? {};
    let recipeMd: string | undefined;
    if ((action === "install" || action === "update") && payload.id) {
      const recipe = await registry.get(payload.id);
      if (!recipe) return json({ error: `recipe ${payload.id} not found` }, 404);
      recipeMd = recipe.md;
      if (action === "install") await registry.bump(payload.id);
    }
    if ((action === "uninstall" || action === "install" || action === "update") && !payload.id) {
      return json({ error: "payload.id is required" }, 400);
    }
    const commandId = crypto.randomUUID();
    const result = await hub.command(agentId, {
      commandId,
      action,
      payload: { ...payload, recipe_md: recipeMd },
    });
    return json({ ok: true, commandId, ...result });
  }

  /* ---------------------------------------------------------------- */
  /* Registry                                                          */
  /* ---------------------------------------------------------------- */

  if (path === "/api/repo.json" && method === "GET") {
    const recipes = await registry.list();
    return json(
      {
        name: "homeintosh",
        updated_at: now(),
        recipes: recipes.map((recipe) => ({ id: recipe.id, md: recipe.md })),
      },
      200,
      PUBLIC_HEADERS,
    );
  }

  if (path === "/api/recipes" && method === "GET") {
    const recipes = await registry.list();
    return json({ recipes }, 200, PUBLIC_HEADERS);
  }

  if (path === "/api/recipes" && method === "POST") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const body = (await request.json()) as PublishBody;
    const stored = await publishRecipe(body, registry, env, url, user);
    return json({ recipe: stored }, 201);
  }

  if (path === "/api/import" && method === "POST") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const body = (await request.json()) as { url?: string };
    if (!body.url) return json({ error: "missing GitHub url" }, 400);
    const draft = await importFromGithub(body.url, env);
    return json({ draft });
  }

  if (path === "/api/favorites" && method === "GET") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    return json({ favorites: user.id === "admin" ? [] : await registry.favorites(user.id) });
  }

  if (path === "/api/favorites" && method === "POST") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const body = (await request.json()) as { recipe_id?: string; favorite?: boolean };
    if (!body.recipe_id) return json({ error: "recipe_id is required" }, 400);
    const favorite = body.favorite !== false;
    if (user.id !== "admin") {
      await registry.setFavorite(user.id, body.recipe_id, favorite);
    }
    return json({ ok: true, favorite });
  }

  if (path === "/api/comments" && method === "GET") {
    const recipe = url.searchParams.get("recipe");
    if (!recipe) return json({ error: "recipe is required" }, 400);
    return json({ comments: await registry.comments(recipe) }, 200, PUBLIC_HEADERS);
  }

  if (path === "/api/comments" && method === "POST") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    if (user.id === "admin") return json({ error: "inicia sesión con una cuenta para comentar" }, 403);
    const body = (await request.json()) as { recipe_id?: string; body?: string };
    const text = String(body.body ?? "").trim();
    if (!body.recipe_id || !text) return json({ error: "faltan recipe_id o texto" }, 400);
    if (text.length > 2000) return json({ error: "comentario demasiado largo" }, 400);
    const comment = await registry.addComment(body.recipe_id, user, text);
    return json({ comment }, 201);
  }

  const commentMatch = path.match(/^\/api\/comments\/([^/]+)$/);
  if (commentMatch && method === "DELETE") {
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const removed = await registry.deleteComment(decodeURIComponent(commentMatch[1]), user);
    if (!removed) return json({ error: "comentario no encontrado" }, 404);
    return json({ ok: true });
  }

  const iconMatch = path.match(/^\/api\/icon\/([^/]+)$/);
  if (iconMatch && method === "GET") {
    const icon = await registry.icon(decodeURIComponent(iconMatch[1]));
    if (!icon) return new Response("not found", { status: 404 });
    return new Response(icon.bytes, {
      headers: {
        "content-type": icon.mime || "image/png",
        "cache-control": "public, max-age=86400",
        "access-control-allow-origin": "*",
      },
    });
  }

  const recipeMatch = path.match(/^\/api\/recipes\/([^/]+)$/);
  if (recipeMatch) {
    const id = decodeURIComponent(recipeMatch[1]);
    if (method === "GET") {
      const recipe = await registry.get(id);
      if (!recipe) return json({ error: "recipe not found" }, 404);
      return json({ recipe });
    }
    const user = await sessionUser(request, env, url);
    if (!user) return unauthorized();
    const existing = await registry.get(id);
    if (!existing) return json({ error: "recipe not found" }, 404);
    if (user.id !== "admin" && existing.owner_id !== user.id) {
      return json({ error: "esta receta no es tuya" }, 403);
    }
    if (method === "PUT") {
      const body = (await request.json()) as PublishBody;
      if (slug(body.id) !== id) return json({ error: "id cannot change" }, 400);
      const stored = await publishRecipe(body, registry, env, url, user, existing);
      return json({ recipe: stored });
    }
    if (method === "DELETE") {
      await registry.remove(id);
      return json({ ok: true });
    }
  }

  if (path === "/api/stats" && method === "GET") {
    const recipes = await registry.list();
    const agents = await hub.agents();
    const comments = recipes.reduce((sum, recipe) => sum + (recipe.comment_count || 0), 0);
    return json({
      recipes: recipes.length,
      installs: recipes.reduce((sum, recipe) => sum + (recipe.installs || 0), 0),
      comments,
      agents: agents.length,
      online: agents.filter((agent) => agent.online).length,
    });
  }

  return json({ error: "not found" }, 404);
}

/* ------------------------------------------------------------------ */
/* Auth helpers                                                        */
/* ------------------------------------------------------------------ */

function isAdmin(request: Request, env: Env, url: URL): boolean {
  if (!env.DASHBOARD_TOKEN) return false;
  return safeEqual(tokenFrom(request, url), env.DASHBOARD_TOKEN);
}

async function sessionUser(request: Request, env: Env, url: URL): Promise<UserPublic | null> {
  const token = tokenFrom(request, url);
  if (!token) return null;
  if (env.DASHBOARD_TOKEN && safeEqual(token, env.DASHBOARD_TOKEN)) return ADMIN;
  const registry = env.REGISTRY.getByName("registry");
  return registry.userForToken(token);
}

function tokenFrom(request: Request, url: URL): string {
  const header = request.headers.get("authorization") ?? "";
  if (header.toLowerCase().startsWith("bearer ")) return header.slice(7).trim();
  return url.searchParams.get("token") ?? "";
}

function unauthorized() {
  return json({ error: "unauthorized" }, 401);
}

function json(data: unknown, status = 200, headers: Record<string, string> = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...JSON_HEADERS, ...headers },
  });
}

function now() {
  return Math.floor(Date.now() / 1000);
}

function safeEqual(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let result = 0;
  for (let index = 0; index < a.length; index += 1) {
    result |= a.charCodeAt(index) ^ b.charCodeAt(index);
  }
  return result === 0;
}

function slug(value: string): string {
  return value
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 64);
}

function randomHex(bytes: number): string {
  const buffer = new Uint8Array(bytes);
  crypto.getRandomValues(buffer);
  return [...buffer].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function passwordHash(password: string, salt: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"],
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", salt: new TextEncoder().encode(salt), iterations: 120_000, hash: "SHA-256" },
    key,
    256,
  );
  return [...new Uint8Array(bits)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

/* ------------------------------------------------------------------ */
/* Recipe storage                                                      */
/* ------------------------------------------------------------------ */

const RECIPE_SELECT = `
  SELECT r.id, r.name, r.version, r.creator, r.description, r.homepage, r.license, r.tags, r.md,
         r.readme, r.github, (r.icon IS NOT NULL) AS has_icon, r.installs, r.updated_at,
         r.owner_id, u.handle AS owner_handle,
         (SELECT COUNT(*) FROM favorites f WHERE f.recipe_id = r.id) AS favorite_count,
         (SELECT COUNT(*) FROM comments c WHERE c.recipe_id = r.id) AS comment_count
  FROM recipes r LEFT JOIN users u ON u.id = r.owner_id
`;

export class Registry extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS recipes (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        version TEXT NOT NULL,
        creator TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '',
        homepage TEXT,
        license TEXT,
        tags TEXT NOT NULL DEFAULT '[]',
        md TEXT NOT NULL,
        readme TEXT NOT NULL DEFAULT '',
        github TEXT,
        icon BLOB,
        icon_mime TEXT,
        installs INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL
      )
    `);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        email TEXT NOT NULL UNIQUE,
        handle TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        salt TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    `);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS sessions (
        token_hash TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL
      )
    `);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS favorites (
        user_id TEXT NOT NULL,
        recipe_id TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        PRIMARY KEY (user_id, recipe_id)
      )
    `);
    ctx.storage.sql.exec(`
      CREATE TABLE IF NOT EXISTS comments (
        id TEXT PRIMARY KEY,
        recipe_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        body TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    `);
    try {
      const columns = ctx.storage.sql.exec("PRAGMA table_info(recipes)").toArray();
      if (!columns.some((column) => column.name === "owner_id")) {
        ctx.storage.sql.exec("ALTER TABLE recipes ADD COLUMN owner_id TEXT");
      }
    } catch (error) {
      console.warn("recipe migration", error);
    }
  }

  async list(): Promise<RecipeRecord[]> {
    const rows = this.ctx.storage.sql
      .exec(`${RECIPE_SELECT} ORDER BY r.name COLLATE NOCASE ASC`)
      .toArray();
    return rows.map((row) => rowToRecipe(row));
  }

  async get(id: string): Promise<RecipeRecord | null> {
    const rows = this.ctx.storage.sql.exec(`${RECIPE_SELECT} WHERE r.id = ?`, id).toArray();
    return rows.length ? rowToRecipe(rows[0]) : null;
  }

  async put(
    record: Omit<
      RecipeRecord,
      "has_icon" | "installs" | "updated_at" | "bin" | "git" | "app" | "owner_handle" | "favorite_count" | "comment_count"
    >,
  ): Promise<void> {
    this.ctx.storage.sql.exec(
      `INSERT INTO recipes
        (id, name, version, creator, description, homepage, license, tags, md, readme, github, owner_id, installs, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?)
       ON CONFLICT(id) DO UPDATE SET
         name = excluded.name, version = excluded.version, creator = excluded.creator,
         description = excluded.description, homepage = excluded.homepage, license = excluded.license,
         tags = excluded.tags, md = excluded.md, readme = excluded.readme, github = excluded.github,
         owner_id = COALESCE(excluded.owner_id, recipes.owner_id),
         updated_at = excluded.updated_at`,
      record.id,
      record.name,
      record.version,
      record.creator,
      record.description,
      record.homepage,
      record.license,
      JSON.stringify(record.tags),
      record.md,
      record.readme,
      record.github,
      record.owner_id,
      now(),
    );
  }

  async setIcon(id: string, bytes: ArrayBuffer, mime: string): Promise<void> {
    this.ctx.storage.sql.exec(
      "UPDATE recipes SET icon = ?, icon_mime = ? WHERE id = ?",
      new Uint8Array(bytes),
      mime,
      id,
    );
  }

  async remove(id: string): Promise<void> {
    this.ctx.storage.sql.exec("DELETE FROM recipes WHERE id = ?", id);
    this.ctx.storage.sql.exec("DELETE FROM comments WHERE recipe_id = ?", id);
    this.ctx.storage.sql.exec("DELETE FROM favorites WHERE recipe_id = ?", id);
  }

  async icon(id: string): Promise<{ bytes: ArrayBuffer; mime: string } | null> {
    const rows = this.ctx.storage.sql
      .exec("SELECT icon, icon_mime FROM recipes WHERE id = ?", id)
      .toArray();
    if (!rows.length || !rows[0].icon) return null;
    const raw = rows[0].icon as ArrayBuffer;
    return { bytes: raw, mime: (rows[0].icon_mime as string) || "image/png" };
  }

  async bump(id: string): Promise<void> {
    this.ctx.storage.sql.exec("UPDATE recipes SET installs = installs + 1 WHERE id = ?", id);
  }

  /* Users */

  async createUser(email: string, handle: string, password: string): Promise<UserPublic> {
    const id = crypto.randomUUID();
    const salt = randomHex(16);
    const hash = await passwordHash(password, salt);
    this.ctx.storage.sql.exec(
      "INSERT INTO users (id, email, handle, password_hash, salt, created_at) VALUES (?, ?, ?, ?, ?, ?)",
      id,
      email,
      handle,
      hash,
      salt,
      now(),
    );
    return { id, email, handle, created_at: now() };
  }

  async verifyLogin(email: string, password: string): Promise<UserPublic | null> {
    const rows = this.ctx.storage.sql
      .exec("SELECT id, email, handle, password_hash, salt, created_at FROM users WHERE email = ?", email)
      .toArray();
    if (!rows.length) return null;
    const row = rows[0];
    const hash = await passwordHash(password, row.salt as string);
    if (!safeEqual(hash, row.password_hash as string)) return null;
    return {
      id: row.id as string,
      email: row.email as string,
      handle: row.handle as string,
      created_at: Number(row.created_at) || 0,
    };
  }

  async createSession(userId: string): Promise<string> {
    const token = randomHex(32);
    const hash = await sha256Hex(token);
    this.ctx.storage.sql.exec(
      "INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
      hash,
      userId,
      now(),
      now() + SESSION_TTL,
    );
    this.ctx.storage.sql.exec("DELETE FROM sessions WHERE expires_at < ?", now());
    return token;
  }

  async userForToken(token: string): Promise<UserPublic | null> {
    const hash = await sha256Hex(token);
    const rows = this.ctx.storage.sql
      .exec(
        `SELECT u.id, u.email, u.handle, u.created_at
         FROM sessions s JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = ? AND s.expires_at > ?`,
        hash,
        now(),
      )
      .toArray();
    if (!rows.length) return null;
    const row = rows[0];
    return {
      id: row.id as string,
      email: row.email as string,
      handle: row.handle as string,
      created_at: Number(row.created_at) || 0,
    };
  }

  async deleteSession(token: string): Promise<void> {
    const hash = await sha256Hex(token);
    this.ctx.storage.sql.exec("DELETE FROM sessions WHERE token_hash = ?", hash);
  }

  /* Favorites */

  async favorites(userId: string): Promise<string[]> {
    return this.ctx.storage.sql
      .exec("SELECT recipe_id FROM favorites WHERE user_id = ? ORDER BY created_at DESC", userId)
      .toArray()
      .map((row) => row.recipe_id as string);
  }

  async setFavorite(userId: string, recipeId: string, favorite: boolean): Promise<void> {
    if (favorite) {
      this.ctx.storage.sql.exec(
        "INSERT OR IGNORE INTO favorites (user_id, recipe_id, created_at) VALUES (?, ?, ?)",
        userId,
        recipeId,
        now(),
      );
    } else {
      this.ctx.storage.sql.exec(
        "DELETE FROM favorites WHERE user_id = ? AND recipe_id = ?",
        userId,
        recipeId,
      );
    }
  }

  /* Comments */

  async comments(recipeId: string): Promise<CommentRecord[]> {
    return this.ctx.storage.sql
      .exec(
        `SELECT c.id, c.recipe_id, c.user_id, c.body, c.created_at, u.handle
         FROM comments c JOIN users u ON u.id = c.user_id
         WHERE c.recipe_id = ? ORDER BY c.created_at DESC`,
        recipeId,
      )
      .toArray()
      .map((row) => ({
        id: row.id as string,
        recipe_id: row.recipe_id as string,
        user_id: row.user_id as string,
        handle: row.handle as string,
        body: row.body as string,
        created_at: Number(row.created_at) || 0,
      }));
  }

  async addComment(recipeId: string, user: UserPublic, body: string): Promise<CommentRecord> {
    const comment: CommentRecord = {
      id: crypto.randomUUID(),
      recipe_id: recipeId,
      user_id: user.id,
      handle: user.handle,
      body,
      created_at: now(),
    };
    this.ctx.storage.sql.exec(
      "INSERT INTO comments (id, recipe_id, user_id, body, created_at) VALUES (?, ?, ?, ?, ?)",
      comment.id,
      comment.recipe_id,
      comment.user_id,
      comment.body,
      comment.created_at,
    );
    return comment;
  }

  async deleteComment(id: string, user: UserPublic): Promise<boolean> {
    const rows = this.ctx.storage.sql
      .exec("SELECT user_id FROM comments WHERE id = ?", id)
      .toArray();
    if (!rows.length) return false;
    if (user.id !== "admin" && rows[0].user_id !== user.id) return false;
    this.ctx.storage.sql.exec("DELETE FROM comments WHERE id = ?", id);
    return true;
  }
}

function rowToRecipe(row: Record<string, unknown>): RecipeRecord {
  let tags: string[] = [];
  try {
    tags = JSON.parse((row.tags as string) || "[]");
  } catch {
    tags = [];
  }
  const md = (row.md as string) || "";
  const meta = parseFrontmatter(md).meta;
  const binMap = map(meta.bin);
  const gitMap = map(meta.git);
  const appMap = map(meta.app);
  const binUrl = str(meta.bin) || str(meta.bin_url) || binMap.url || "";
  const gitUrl = str(meta.git_url) || gitMap.url || "";
  const appUrl = str(meta.app) || str(meta.app_url) || appMap.url || "";
  return {
    id: row.id as string,
    name: row.name as string,
    version: (row.version as string) || "0.0.0",
    creator: (row.creator as string) || "",
    description: (row.description as string) || "",
    homepage: (row.homepage as string) || null,
    license: (row.license as string) || null,
    tags,
    md,
    readme: (row.readme as string) || "",
    github: (row.github as string) || null,
    has_icon: Number(row.has_icon) || 0,
    installs: Number(row.installs) || 0,
    updated_at: Number(row.updated_at) || 0,
    owner_id: (row.owner_id as string) || null,
    owner_handle: (row.owner_handle as string) || null,
    favorite_count: Number(row.favorite_count) || 0,
    comment_count: Number(row.comment_count) || 0,
    bin: binUrl ? { url: binUrl } : null,
    git: gitUrl
      ? {
          url: gitUrl,
          rev: str(meta.git_rev) || gitMap.rev || "",
          commands:
            gitMap.commands || gitMap.build || str(meta.git_commands) || str(meta.build) || "",
        }
      : null,
    app: appUrl ? { url: appUrl } : null,
  };
}

/* ------------------------------------------------------------------ */
/* Realtime hub                                                        */
/* ------------------------------------------------------------------ */

interface Attachment {
  role: "agent" | "browser";
  agentId?: string;
  name?: string;
}

export class Hub extends DurableObject<Env> {
  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname !== "/ws") return json({ error: "not found" }, 404);
    if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") {
      return json({ error: "expected websocket" }, 426);
    }
    const role = url.searchParams.get("role") === "agent" ? "agent" : "browser";
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    const attachment: Attachment = {
      role,
      agentId: role === "agent" ? url.searchParams.get("agentId") || "mac" : undefined,
      name: role === "agent" ? url.searchParams.get("name") || "Mac" : undefined,
    };
    this.ctx.acceptWebSocket(server, [role]);
    server.serializeAttachment(attachment);

    if (role === "browser") {
      server.send(JSON.stringify({ type: "agents", agents: await this.agents() }));
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  async agents(): Promise<Array<AgentMeta & { online: boolean }>> {
    const stored = await this.ctx.storage.list<AgentMeta>({ prefix: "agent:" });
    const online = new Map<string, AgentMeta>();
    for (const socket of this.ctx.getWebSockets("agent")) {
      const attachment = socket.deserializeAttachment() as Attachment | null;
      const id = attachment?.agentId;
      if (!id) continue;
      const meta = await this.ctx.storage.get<AgentMeta>(`agent:${id}`);
      online.set(id, {
        ...(meta ?? {
          id,
          name: attachment.name || id,
          platform: "darwin",
          arch: "x86_64",
          daemon: "",
          installed: [],
          last_seen: now(),
        }),
        last_seen: now(),
      });
    }
    const all = new Map<string, AgentMeta & { online: boolean }>();
    for (const [key, meta] of stored) {
      const id = key.slice("agent:".length);
      all.set(id, { ...meta, id, online: online.has(id) });
    }
    for (const [id, meta] of online) {
      all.set(id, { ...meta, online: true });
    }
    return [...all.values()].sort((a, b) => {
      if (a.online !== b.online) return a.online ? -1 : 1;
      return a.name.localeCompare(b.name);
    });
  }

  async command(
    agentId: string,
    command: { commandId: string; action: string; payload: Record<string, unknown> },
  ): Promise<{ agent: string }> {
    for (const socket of this.ctx.getWebSockets("agent")) {
      const attachment = socket.deserializeAttachment() as Attachment | null;
      if (attachment?.agentId !== agentId) continue;
      socket.send(JSON.stringify({ type: "command", ...command }));
      return { agent: attachment.name || agentId };
    }
    throw new Error(`agent ${agentId} is not connected`);
  }

  async webSocketMessage(socket: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    if (typeof raw !== "string") return;
    let message: Record<string, unknown>;
    try {
      message = JSON.parse(raw);
    } catch {
      return;
    }
    const attachment = socket.deserializeAttachment() as Attachment | null;
    if (!attachment) return;

    if (attachment.role === "browser") {
      if (message.type === "ping") socket.send(JSON.stringify({ type: "pong" }));
      return;
    }

    const agentId = attachment.agentId || "mac";
    if (message.type === "hello") {
      const agent = (message.agent ?? {}) as Partial<AgentMeta>;
      const meta: AgentMeta = {
        id: agentId,
        name: agent.name || attachment.name || agentId,
        platform: agent.platform || "darwin",
        arch: agent.arch || "x86_64",
        daemon: agent.daemon || "",
        installed: (message.installed as AgentMeta["installed"]) ?? [],
        recipes: Number(message.recipes) || 0,
        last_seen: now(),
      };
      socket.serializeAttachment({ ...attachment, name: meta.name });
      await this.ctx.storage.put(`agent:${agentId}`, meta);
      this.broadcast({ type: "agents", agents: await this.agents() });
      socket.send(JSON.stringify({ type: "hello_ack", agentId }));
      return;
    }

    if (message.type === "installed") {
      const meta = await this.ctx.storage.get<AgentMeta>(`agent:${agentId}`);
      if (meta) {
        meta.installed = (message.installed as AgentMeta["installed"]) ?? meta.installed;
        meta.last_seen = now();
        await this.ctx.storage.put(`agent:${agentId}`, meta);
      }
      this.broadcast({
        type: "installed",
        agentId,
        installed: (message.installed as AgentMeta["installed"]) ?? [],
      });
      this.broadcast({ type: "agents", agents: await this.agents() });
      return;
    }

    if (message.type === "job" || message.type === "ack" || message.type === "snapshot") {
      this.broadcast({ ...message, agentId });
      return;
    }
  }

  async webSocketClose(socket: WebSocket): Promise<void> {
    const attachment = socket.deserializeAttachment() as Attachment | null;
    if (attachment?.role === "agent") {
      this.broadcast({ type: "agents", agents: await this.agents() });
    }
  }

  async webSocketError(socket: WebSocket, error: unknown): Promise<void> {
    console.error("hub websocket error", error);
    await this.webSocketClose(socket);
  }

  private broadcast(message: unknown): void {
    const payload = JSON.stringify(message);
    for (const socket of this.ctx.getWebSockets("browser")) {
      try {
        socket.send(payload);
      } catch {
        // socket already gone
      }
    }
  }
}

/* ------------------------------------------------------------------ */
/* Publishing                                                          */
/* ------------------------------------------------------------------ */

async function publishRecipe(
  body: PublishBody,
  registry: DurableObjectStub<Registry>,
  env: Env,
  url: URL,
  user: UserPublic,
  existing?: RecipeRecord,
): Promise<RecipeRecord> {
  const id = slug(body.id || body.name || "");
  if (!id) throw new Error("recipe needs a name or id");
  if (!body.bin_url && !body.git_url && !body.app_url) {
    throw new Error("recipe needs a download link (bin or app) or a git repository");
  }
  if (body.git_url) {
    const commands = (body.git_commands || body.git_build || "")
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean);
    if (!commands.length) {
      throw new Error("git recipes need at least one command");
    }
  }
  const origin = env.PUBLIC_ORIGIN || url.origin;
  const name = (body.name || id).trim();
  const version = (body.version || "0.0.0").trim();
  const tags = (body.tags ?? []).map((tag) => String(tag).trim()).filter(Boolean);
  const readme = (body.readme || "").trim();
  const description =
    (body.description || firstParagraph(readme) || "").replace(/\s+/g, " ").trim();
  const icon = body.icon_data_url ? parseDataUrl(body.icon_data_url) : null;
  const hasIcon = icon || existing?.has_icon;
  const iconUrl = hasIcon ? `${origin}/api/icon/${id}` : "";

  const md = buildMarkdown({
    ...body,
    id,
    name,
    version,
    description,
    tags,
    readme,
    icon: iconUrl,
    bin_url: body.bin_url?.trim(),
    git_url: body.git_url?.trim(),
    app_url: body.app_url?.trim(),
  });

  await registry.put({
    id,
    name,
    version,
    creator: (body.creator || user.handle).trim(),
    description,
    homepage: body.homepage?.trim() || null,
    license: body.license?.trim() || null,
    tags,
    md,
    readme,
    github: body.github_url?.trim() || null,
    owner_id: existing?.owner_id ?? (user.id === "admin" ? null : user.id),
  });
  if (icon) {
    try {
      await registry.setIcon(id, icon.bytes, icon.mime);
    } catch (error) {
      console.warn("could not store icon", error);
    }
  }
  const stored = await registry.get(id);
  if (!stored) throw new Error("recipe was not saved");
  return stored;
}

function buildMarkdown(body: PublishBody & { icon?: string }): string {
  const lines = ["---"];
  lines.push(`id: ${body.id}`);
  lines.push(`name: ${singleLine(body.name)}`);
  lines.push(`version: ${singleLine(body.version)}`);
  if (body.creator) lines.push(`creator: ${singleLine(body.creator)}`);
  if (body.description) lines.push(`description: ${singleLine(body.description)}`);
  if (body.homepage) lines.push(`homepage: ${body.homepage.trim()}`);
  if (body.license) lines.push(`license: ${body.license.trim()}`);
  if (body.tags?.length) lines.push(`tags: [${body.tags.map(singleLine).join(", ")}]`);
  if (body.icon) lines.push(`icon: ${body.icon}`);
  if (body.bin_url) {
    lines.push(`bin: ${body.bin_url.trim()}`);
  }
  if (body.app_url) {
    lines.push(`app: ${body.app_url.trim()}`);
  }
  if (body.git_url) {
    lines.push("git:");
    lines.push(`  url: ${body.git_url.trim()}`);
    if (body.git_rev) lines.push(`  rev: ${body.git_rev.trim()}`);
    const commands = (body.git_commands || body.git_build || "")
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean);
    if (commands.length) {
      lines.push("  commands:");
      for (const command of commands) lines.push(`    - ${command}`);
    }
  }
  lines.push("---", "");
  lines.push(`# ${body.name}`, "");
  if (body.description) lines.push(body.description, "");
  lines.push((body.readme || "").trim());
  return lines.join("\n").trimEnd() + "\n";
}

function singleLine(value: string): string {
  return String(value).replace(/\s+/g, " ").trim();
}

function firstParagraph(readme: string): string {
  for (const line of readme.split("\n")) {
    const trimmed = line.trim();
    if (
      !trimmed ||
      trimmed.startsWith("#") ||
      trimmed.startsWith("```") ||
      trimmed.startsWith("![") ||
      trimmed.startsWith(">") ||
      trimmed.startsWith("|") ||
      trimmed.startsWith("[")
    ) {
      continue;
    }
    return trimmed.replace(/\*\*/g, "").replace(/`/g, "");
  }
  return "";
}

function parseDataUrl(dataUrl: string): { bytes: ArrayBuffer; mime: string } | null {
  const match = dataUrl.match(/^data:([^;]+);base64,(.+)$/s);
  if (!match) return null;
  const binary = atob(match[2]);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) {
    bytes[index] = binary.charCodeAt(index);
  }
  return { bytes: bytes.buffer, mime: match[1] };
}

/* ------------------------------------------------------------------ */
/* GitHub import                                                       */
/* ------------------------------------------------------------------ */

interface GithubDraft {
  id: string;
  name: string;
  version: string;
  creator: string;
  description: string;
  homepage: string;
  license: string;
  tags: string[];
  github_url: string;
  readme: string;
  icon_data_url: string;
  bin_url: string;
  git_url: string;
  git_rev: string;
  git_commands: string;
  app_url: string;
  release_assets: Array<{ name: string; url: string; size: number }>;
  warnings: string[];
}

async function importFromGithub(input: string, env: Env): Promise<GithubDraft> {
  const parsed = parseGithubUrl(input);
  if (!parsed) throw new Error("Expected a URL like https://github.com/owner/repo");
  const { owner, repo } = parsed;
  const headers: Record<string, string> = {
    accept: "application/vnd.github+json",
    "user-agent": "homeintosh-hub",
  };
  if (env.GITHUB_TOKEN) headers.authorization = `Bearer ${env.GITHUB_TOKEN}`;

  const repoResponse = await fetch(`https://api.github.com/repos/${owner}/${repo}`, { headers });
  if (!repoResponse.ok) {
    throw new Error(`GitHub returned ${repoResponse.status} for ${owner}/${repo}`);
  }
  const info = (await repoResponse.json()) as {
    name: string;
    full_name: string;
    description: string | null;
    html_url: string;
    default_branch: string;
    clone_url: string;
    topics?: string[];
    license?: { spdx_id?: string } | null;
    owner?: { login?: string };
  };

  const warnings: string[] = [];
  const [readme, contents, release] = await Promise.all([
    fetchReadme(owner, repo, headers).catch(() => ""),
    fetchContents(owner, repo, info.default_branch, headers).catch(() => []),
    fetchLatestRelease(owner, repo, headers).catch(() => null),
  ]);

  const frontmatter = parseFrontmatter(readme);
  const meta = frontmatter.meta;
  const body = frontmatter.body || readme;

  let iconData = "";
  const iconEntry = contents.find((entry) => entry.name.toLowerCase() === "icon.png");
  try {
    if (iconEntry && iconEntry.size < 512 * 1024) {
      const response = await fetch(iconEntry.download_url, { headers: { "user-agent": "homeintosh-hub" } });
      if (response.ok) {
        const bytes = await response.arrayBuffer();
        if (bytes.byteLength <= 512 * 1024) {
          iconData = `data:image/png;base64,${bytesToBase64(new Uint8Array(bytes))}`;
        }
      }
    }
  } catch {
    warnings.push("icon.png could not be downloaded");
  }
  if (!iconData) warnings.push("no icon.png at the repository root");

  const version =
    str(meta.version) ||
    (release?.tag_name ? String(release.tag_name).replace(/^v/, "") : "") ||
    "HEAD";
  const id = slug(str(meta.id) || str(meta.name) || info.name);
  const name = str(meta.name) || info.name;
  const creator = str(meta.creator) || str(meta.author) || info.owner?.login || owner;
  const description =
    str(meta.description) || info.description || firstParagraph(body) || "";
  const tags = list(meta.tags).length ? list(meta.tags) : (info.topics ?? []);

  const rootNames = new Set(contents.map((entry) => entry.name.toLowerCase()));
  const guessedBuild = guessBuild(rootNames, id);
  const assets = (release?.assets ?? []).map((asset) => ({
    name: asset.name as string,
    url: asset.browser_download_url as string,
    size: Number(asset.size) || 0,
  }));
  const platformAsset = pickAsset(assets);
  const appAsset = pickAppAsset(assets);
  const binFromMeta = map(meta.bin);
  const appFromMeta = map(meta.app);
  const gitMap = map(meta.git);

  const binUrl =
    str(meta.bin) ||
    str(meta.bin_url) ||
    binFromMeta.url ||
    platformAsset?.url ||
    "";
  const appUrl =
    str(meta.app) ||
    str(meta.app_url) ||
    appFromMeta.url ||
    appAsset?.url ||
    "";
  const gitUrl = str(meta.git_url) || gitMap.url || info.clone_url;
  const gitCommands =
    gitMap.commands ||
    gitMap.build ||
    str(meta.git_commands) ||
    str(meta.build) ||
    guessedBuild.command;

  if (!platformAsset) {
    warnings.push("no macOS archive in the latest release; fill the bin link by hand");
  }
  if (!release) warnings.push("repository has no releases");

  return {
    id,
    name,
    version,
    creator,
    description,
    homepage: str(meta.homepage) || info.html_url,
    license: str(meta.license) || info.license?.spdx_id || "",
    tags,
    github_url: info.html_url,
    readme: body.trim(),
    icon_data_url: iconData,
    bin_url: binUrl,
    git_url: gitUrl,
    git_rev: str(meta.git_rev) || gitMap.rev || version,
    git_commands: gitCommands,
    app_url: appUrl,
    release_assets: assets,
    warnings,
  };
}

function parseGithubUrl(input: string): { owner: string; repo: string } | null {
  const cleaned = input.trim().replace(/\.git$/, "");
  const match = cleaned.match(/github\.com[/:]([^/\s]+)\/([^/\s#?]+)/i);
  if (!match) return null;
  return { owner: match[1], repo: match[2] };
}

async function fetchReadme(owner: string, repo: string, headers: Record<string, string>) {
  const response = await fetch(`https://api.github.com/repos/${owner}/${repo}/readme`, {
    headers: { ...headers, accept: "application/vnd.github.raw+json" },
  });
  if (!response.ok) return "";
  return response.text();
}

interface GithubContent {
  name: string;
  path: string;
  size: number;
  download_url: string;
}

async function fetchContents(
  owner: string,
  repo: string,
  branch: string,
  headers: Record<string, string>,
): Promise<GithubContent[]> {
  const response = await fetch(
    `https://api.github.com/repos/${owner}/${repo}/contents?ref=${encodeURIComponent(branch)}`,
    { headers },
  );
  if (!response.ok) return [];
  const data = (await response.json()) as unknown;
  return Array.isArray(data) ? (data as GithubContent[]) : [];
}

async function fetchLatestRelease(owner: string, repo: string, headers: Record<string, string>) {
  const response = await fetch(`https://api.github.com/repos/${owner}/${repo}/releases/latest`, {
    headers,
  });
  if (!response.ok) return null;
  return (await response.json()) as {
    tag_name?: string;
    assets?: Array<{ name: string; browser_download_url: string; size: number }>;
  };
}

function pickAsset(assets: Array<{ name: string; url: string; size: number }>) {
  const mac = assets.filter((asset) => /darwin|macos|mac os|osx|apple/i.test(asset.name));
  const intel = mac.filter((asset) => /x86_64|amd64|x64|universal/i.test(asset.name));
  const useful = (list: typeof assets) =>
    list
      .filter((asset) => /\.(tar\.gz|tgz|zip)$/i.test(asset.name))
      .filter((asset) => !/(sha256|sha512|checksums|\.sig$)/i.test(asset.name))
      .sort((a, b) => a.name.length - b.name.length);
  const chosen = useful(intel)[0] || useful(mac)[0] || useful(assets)[0];
  return chosen;
}

function pickAppAsset(assets: Array<{ name: string; url: string; size: number }>) {
  const mac = assets.filter((asset) => /darwin|macos|mac os|osx|apple|universal/i.test(asset.name));
  const intel = mac.filter((asset) => /x86_64|amd64|x64|universal|intel/i.test(asset.name));
  const useful = (list: typeof assets) =>
    list
      .filter((asset) => /\.(dmg|zip|tar\.gz|tgz)$/i.test(asset.name))
      .filter((asset) => !/(sha256|sha512|checksums|\.sig$)/i.test(asset.name))
      .sort((a, b) => {
        const score = (name: string) => (/\.dmg$/i.test(name) ? 0 : 1);
        return score(a.name) - score(b.name) || a.name.length - b.name.length;
      });
  return useful(intel)[0] || useful(mac)[0] || useful(assets)[0];
}

function guessBuild(files: Set<string>, id: string): { command: string; binary: string } {
  if (files.has("cargo.toml")) {
    return { command: "cargo build --release", binary: `target/release/${id}` };
  }
  if (files.has("go.mod")) {
    return { command: `go build -o ${id} .`, binary: id };
  }
  if (files.has("package.json")) {
    return { command: "npm ci\nnpm run build", binary: `dist/${id}` };
  }
  if (files.has("makefile")) {
    return { command: "make", binary: id };
  }
  if (files.has("cmakelists.txt")) {
    return {
      command: "cmake -B build -DCMAKE_BUILD_TYPE=Release\ncmake --build build",
      binary: `build/${id}`,
    };
  }
  return { command: "", binary: id };
}

function parseFrontmatter(markdown: string): { meta: Record<string, unknown>; body: string } {
  const text = markdown.replace(/\r\n/g, "\n");
  const lines = text.split("\n");
  if (lines[0]?.trim() !== "---") return { meta: {}, body: text };
  let end = -1;
  for (let index = 1; index < lines.length; index += 1) {
    if (lines[index].trim() === "---") {
      end = index;
      break;
    }
  }
  if (end < 0) return { meta: {}, body: text };
  const meta: Record<string, unknown> = {};
  let current: string | null = null;
  let block: string[] = [];
  const flush = () => {
    if (!current) return;
    const entries = block.map((line) => line.trim()).filter(Boolean);
    if (entries.length && entries.every((line) => line.startsWith("- "))) {
      meta[current] = entries.map((line) => line.slice(2).trim());
    } else if (entries.length && entries.every((line) => line.includes(":"))) {
      const mapValue: Record<string, string> = {};
      let last = "";
      for (const entry of entries) {
        if (entry.startsWith("- ")) {
          mapValue[last] = `${mapValue[last] ?? ""}\n${entry.slice(2)}`.trim();
        } else {
          const index = entry.indexOf(":");
          last = entry.slice(0, index).trim();
          mapValue[last] = entry.slice(index + 1).trim();
        }
      }
      meta[current] = mapValue;
    } else if (entries.length) {
      meta[current] = entries.join("\n");
    }
  };

  for (let index = 1; index < end; index += 1) {
    const line = lines[index];
    if (!line.trim() || line.trim().startsWith("#")) continue;
    if (/^\s/.test(line)) {
      block.push(line);
      continue;
    }
    flush();
    const colon = line.indexOf(":");
    if (colon < 0) continue;
    const key = line.slice(0, colon).trim();
    const value = line.slice(colon + 1).trim();
    current = key;
    block = [];
    if (value) {
      meta[key] = value;
      current = null;
    }
  }
  flush();
  return { meta, body: lines.slice(end + 1).join("\n").trim() };
}

function str(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

function list(value: unknown): string[] {
  if (Array.isArray(value)) return value.map((item) => String(item).trim()).filter(Boolean);
  if (typeof value === "string" && value.trim()) {
    return value
      .replace(/^\[|\]$/g, "")
      .split(",")
      .map((item) => item.trim())
      .filter(Boolean);
  }
  return [];
}

function map(value: unknown): Record<string, string> {
  return value && typeof value === "object" && !Array.isArray(value)
    ? (value as Record<string, string>)
    : {};
}

function bytesToBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunk = 0x8000;
  for (let index = 0; index < bytes.length; index += chunk) {
    binary += String.fromCharCode(...bytes.subarray(index, index + chunk));
  }
  return btoa(binary);
}
