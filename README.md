# API Platform Gateway – SOAP Demo

Minimal Docker Compose setup: an **API Platform Gateway 1.2.0**, one deployed API
and a **mock SOAP backend**. No CLI, no control plane, no external services.

```
Client ──HTTP POST──▶ gateway-runtime :8080 ──▶ mock-soap :8080
                       /soap-weather/v1.0/weather    /weather (SOAP XML)
```

## Voraussetzungen

- Docker + Docker Compose v2
- `openssl` (auf macOS/Linux normalerweise vorhanden)
- Internetzugang zum Ziehen der Images (`ghcr.io/wso2/...`, `python:alpine`, `curlimages/curl`)

## Start

```bash
docker compose up -d
```

Compose zieht die Images und startet:

| Service | Aufgabe |
|---|---|
| `gateway-controller` | Verwaltet die API-Konfiguration (Management API auf `:9090`) |
| `gateway-runtime` | Der eigentliche Gateway-Traffic (Envoy, HTTP `:8080`, HTTPS `:8443`) |
| `mock-soap` | Kleiner Python-HTTP-Server, beantwortet POST mit einer SOAP-XML-Antwort |
| `deploy-api` | Einmaliger Container: wartet auf den Controller, deployt `api/soap-weather-api.yaml` |

Die API heisst `soap-weather-api-v1.0` und ist nach dem Start unter
`http://localhost:8080/soap-weather/v1.0/weather` erreichbar.

## Testen

```bash
curl -sS -X POST http://localhost:8080/soap-weather/v1.0/weather \
  -H "Content-Type: text/xml" \
  -d '<?xml version="1.0"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/">
  <soapenv:Body>
    <ws:GetWeather xmlns:ws="http://example.com/weather">
      <ws:City>St. Gallen</ws:City>
    </ws:GetWeather>
  </soapenv:Body>
</soapenv:Envelope>'
```

Erwartet: HTTP 200 mit einer SOAP-Antwort (`GetWeatherResponse` mit `City`, `Temperature`, `Condition`).

## Stoppen / zurücksetzen

```bash
docker compose down -v     # Container + Daten-Volume entfernen
docker compose logs -f     # Logs ansehen
```

## Dateien

| Datei | Inhalt |
|---|---|
| `docker-compose.yaml` | Gateway + Mock-SOAP + einmaliges API-Deployment |
| `api/soap-weather-api.yaml` | RestApi-Definition (Kontext `/soap-weather/$version`, Upstream `http://mock-soap:8080`) |
| `mock-soap/server.py` | Mock SOAP-Backend (antwortet auf jeden POST mit SOAP-XML) |
| `scripts/deploy-api.sh` | Wartet auf den Controller und deployt die API per Management REST API |
| `configs/config.toml` | Gateway-Konfiguration (Basic Auth deaktiviert für die lokale Demo) |
| `resources/` | Demo-TLS-Zertifikat und Demo-AES-Key (fest eingecheckt, nur für diese Demo) |

## Optional: API Key vor den SOAP-Endpunkt

Wenn die API zuerst geschützt werden soll, in `api/soap-weather-api.yaml` unter
`spec:` ergänzen:

```yaml
  policies:
    - name: api-key-auth
      version: v1
      params:
        key: API-Key
        in: header
```

Dann `docker compose down -v && docker compose up -d` (Volume-Reset nötig, weil die API
sonst schon als deployt erkannt wird). Den Key legt man mit einem `ApiKey`-Objekt an
(`ap gateway rest-api api-key create`), siehe Choreo-Doku.

## Hinweis

Für die Demo sind das selbstsignierte Listener-Zertifikat und ein AES-256-Demo-Key fest im
Repo (`resources/`) und die Admin-Basic-Auth in `configs/config.toml` deaktiviert — deshalb
braucht es weder Setup-Skript noch Admin-Passwort. Die Management-API auf `:9090` ist damit
lokal ungeschützt; nicht ins Internet exponieren. Für Basic Auth wieder `enabled = true`
setzen, Benutzer/Hash in `config.toml` hinterlegen und dem `deploy-api`-Service die
Credentials mitgeben.
