# Lists the recipes.
default:
    @just --list --unsorted

# Builds everything, then opens the editor in your browser. Stop with Ctrl+C.
preview port="8080": build certificate
    #!/usr/bin/env bash
    set -euo pipefail
    port="{{trim_start_match(port, "port=")}}" # so that port=8090 works too
    url="http://127.0.0.1:$port/"
    if curl -s -o /dev/null --max-time 1 "$url"; then
        echo "Port $port is already in use. Try: just preview 8090" >&2
        exit 1
    fi
    (
        for _ in $(seq 50); do curl -s -o /dev/null "$url" && break; sleep 0.1; done
        if command -v xdg-open >/dev/null; then xdg-open "$url"; elif command -v open >/dev/null; then open "$url"; fi
    ) >/dev/null 2>&1 &
    exec ./zig-out/bin/webstudio-server dist $port {{cert}} {{key}}

# Builds the engine, the interface and the server.
build:
    bun install --frozen-lockfile
    bun run build

# Runs every test.
test: build
    bun run test

# Calls the API of a running preview, for example: just call State
call method body="{}" port="8080":
    grpcurl -plaintext -import-path server -proto webstudio.proto -d '{{body}}' 127.0.0.1:{{port}} webstudio.v1.Engine/{{method}}

cert := "zig-out/dev/cert.pem"
key := "zig-out/dev/key.pem"

# Makes a certificate for this machine, which HTTP/3 needs.
certificate:
    #!/usr/bin/env bash
    set -euo pipefail
    if openssl x509 -checkend 86400 -noout -in {{cert}} >/dev/null 2>&1; then exit 0; fi
    mkdir -p zig-out/dev
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=localhost \
        -addext subjectAltName=DNS:localhost,IP:127.0.0.1 -keyout {{key}} -out {{cert}} 2>/dev/null
