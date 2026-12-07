.PHONY: build daemon app web check test deploy clean

build: daemon app

daemon:
	cargo build --release

app:
	./macos/build-app.sh

web:
	cd web && npm install && npm run build

check:
	cargo check --workspace
	cd web && npm run check
	cd web && npx tsc -p worker/tsconfig.json
	cd macos && swift build

test:
	cargo test --workspace

deploy:
	cd web && npm run build && npx wrangler deploy

clean:
	cargo clean
	rm -rf web/dist web/.astro macos/.build macos/Homeintosh.app
