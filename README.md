# Homeintosh

Gestor de paquetes para **Mac Intel** con una idea sencilla: las recetas viven en un
repositorio, la instalación ocurre en tu Mac y puedes controlarlo todo desde una web o
desde una app nativa.

- **Daemon en Rust** (`homeintosh`) con API y WebSocket ligados a `127.0.0.1`.
- **Cloudflare Workers** para catálogo público, cuentas, comentarios, favoritos y publicación.
- **Panel web en Astro** que envía las órdenes solo al daemon local de quien lo abre.
- **App nativa en SwiftUI** que arranca el daemon y habla con la API local.

Web: <https://homeintosh.thecastledev.es>

Repositorio de recetas de la comunidad:
<https://github.com/TheCastleDev/homeintosh-repo>

## Cómo funciona

```
Navegador / App SwiftUI ── HTTP + WebSocket ──► homeintosh daemon
      │                                        (este Mac, 127.0.0.1:7788)
      │                                             │
      │                                             ▼
      │                                        ~/.homeintosh
      │
      └── HTTPS: catálogo, cuentas y recetas ──► Cloudflare Worker
```

El daemon escucha solo en `127.0.0.1`; no se conecta a un hub remoto y no expone Macs en
la web. La página pública consulta el catálogo en Cloudflare, pero las órdenes y el
progreso pasan por HTTP y WebSocket locales al daemon del mismo Mac.

## Requisitos

- macOS Intel (probado en macOS 26).
- Rust estable.
- Node.js 20+ y npm.
- Xcode Command Line Tools para compilar la app SwiftUI.

## Compilar y ejecutar

```bash
# Daemon + CLI
cargo build --release

# API local + WebSocket local
./target/release/homeintosh serve

# La app nativa, que incluye el daemon en Resources
./macos/build-app.sh
open macos/Homeintosh.app
```

La API local escucha en `http://127.0.0.1:7788`.

### Añadir el catálogo Homeintosh

```bash
./target/release/homeintosh connect https://homeintosh.thecastledev.es
./target/release/homeintosh serve
```

El comando añade el catálogo como repositorio y sincroniza las recetas. No publica la
identidad de este Mac ni habilita control remoto desde Cloudflare.

## CLI

```bash
homeintosh list
homeintosh search ripgrep
homeintosh info ripgrep
homeintosh install ripgrep             # app, bin o git según la receta
homeintosh install ripgrep --app
homeintosh install ripgrep --bin
homeintosh install ripgrep --git
homeintosh uninstall ripgrep
homeintosh sync

homeintosh repo add community https://github.com/TheCastleDev/homeintosh-repo
homeintosh repo list
homeintosh repo remove community

homeintosh status
```

## Formato de receta

Una receta es un Markdown con front matter `---`. Hay tres variantes y una receta puede
declarar una o varias:

En el catálogo web cada receta debe funcionar en Mac Intel. Apple Silicon es opcional; al
publicar se puede marcar esa compatibilidad para filtrar el catálogo. En una receta manual:

```yaml
architectures: [intel, apple-silicon]
```

### `bin`: un único enlace de descarga

```yaml
---
id: ripgrep
name: ripgrep
version: 14.1.1
creator: BurntSushi
tags: [cli, búsqueda]
bin: https://github.com/BurntSushi/ripgrep/releases/download/14.1.1/ripgrep-14.1.1-x86_64-apple-darwin.tar.gz
---
# ripgrep
```

No se admiten hashes ni rutas de binario. Homeintosh descomprime el archivo y detecta
el ejecutable automáticamente.

### `app`: una aplicación de macOS

```yaml
---
id: rectangle
name: Rectangle
version: 2.0.5
app: https://github.com/rxhanson/Rectangle/releases/download/v2.0.5/Rectangle2.0.5.zip
---
# Rectangle
```

El `.dmg`, `.zip` o `.tar.gz` debe contener un `.app`. Homeintosh lo copia a
`/Applications`.

### `git`: repositorio + lista de comandos

```yaml
---
id: homeintosh
name: Homeintosh
version: 0.1.0
git:
  url: https://github.com/TheCastleDev/homeintosh
  rev: main
  commands:
    - command -v cargo >/dev/null || brew install rust
    - cargo build --release
---
# Homeintosh
```

Los comandos se ejecutan en orden dentro del repositorio. Reciben `PREFIX`,
`HOMEINTOSH_PREFIX` y `HOMEINTOSH_ID`. El binario se detecta solo (por ejemplo
`target/release/homeintosh`).

## Repositorios de recetas

Cualquier repo git con una carpeta `recipes/` es un tap válido:

```bash
homeintosh repo add comunitario https://github.com/TheCastleDev/homeintosh-repo
```

El repositorio base incluye validación automática y un workflow de GitHub Actions para
compilar recetas `git` en runners macOS Intel.

## Panel web

Consultar el catálogo e instalar, actualizar o quitar programas desde la web no requiere
cuenta. Hace falta iniciar sesión para publicar recetas y usar funciones asociadas a una cuenta.

```bash
cd web
npm install
npm run dev        # desarrollo
npm run build      # estático en dist/
npx wrangler deploy
```

El Worker sirve el panel y la API (`/api/*`). Las recetas publicadas desde la web se
guardan en Durable Objects y se sirven como `/api/repo.json`, que es el catálogo por
defecto del daemon.

### Variables y secretos

En producción (`web/.prod.vars` o `wrangler secret`):

| Nombre | Uso |
| --- | --- |
| `DASHBOARD_TOKEN` | Token de administrador para la API. |
| `GITHUB_TOKEN` | Opcional, mejora el límite de la importación de GitHub. |
| `PUBLIC_ORIGIN` | Origen público del panel. |

`web/.prod.vars` y `web/.dev.vars` están ignorados por git. **No los subas.**

## Estructura

```
crates/homeintosh-core/   Recetas, repositorios, estado e instalación
crates/homeintoshd/       Daemon, API local, cola de trabajos y WebSocket local
web/                      Panel Astro + Worker con Durable Objects para el registro
macos/                    App SwiftUI y script de empaquetado
```

## Estado

El proyecto está en desarrollo activo. Las instalaciones `bin`, `git` y `app`, el
progreso local en tiempo real y el catálogo web funcionan en macOS Intel.

## Licencia

El código de Homeintosh no incluye una licencia de software; todos los derechos quedan reservados. El repositorio de recetas de la comunidad es un proyecto aparte. Cada receta debe indicar la licencia real del software que describe; 0BSD es una opción muy permisiva para proyectos propios.
