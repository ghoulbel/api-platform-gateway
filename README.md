# API Platform Gateway

```
Client ──HTTP POST──▶ gateway-runtime :8080 ──▶ mock-soap :8080
                       /soap-weather/v1.0/weather    /weather (SOAP XML)
                              │
                              ▼
                       otel-collector :4317/:4318
                        ├─ Traces ─▶ Jaeger (UI :16686)
                        └─ Logs   ─▶ debug-Exporter (docker compose logs)
```

## Start

Die Gateway-Images stammen aus der WSO2-Private-Registry
(`registry.wso2.com/wso2-api-platform-evaluations/sts/...`) und sind auf
`2026.10.0.2` gepinnt. Vor dem ersten Start ist deshalb ein Login mit den
Subscription-/Evaluations-Credentials nötig:

```bash
docker login registry.wso2.com
docker compose up -d
```

Compose zieht die Images und startet Controller, Runtime, Mock-SOAP, OTel-Collector und Jaeger:

| Service | Aufgabe |
|---|---|
| `gateway-controller` | Control Plane: speichert die API-Definitionen und pusht Routen/Policies per xDS an die Runtime; Management-API auf `:9090` |
| `gateway-runtime` | Data Plane: Envoy-Router + Policy-Engine, beantwortet den eigentlichen Traffic auf HTTP `:8080` / HTTPS `:8443`; sendet OTLP-Traces und -Analytics-Logs an den Collector |
| `mock-soap` | Kleiner Python-HTTP-Server, beantwortet POST mit einer SOAP-XML-Antwort |
| `otel-collector` | OpenTelemetry-Collector: nimmt OTLP per gRPC (`:4317`) und HTTP (`:4318`) entgegen und verteilt die Signale an die konfigurierten Backends |
| `jaeger` | Traffic-UI für Traces unter `http://localhost:16686`; Empfänger der vom Collector exportierten Spans |

Die Runtime startet leer und bekommt ihre Konfiguration ausschliesslich vom Controller.
Die API muss darum nach dem Start **einmal über die Management-API deployt** werden
(nächster Abschnitt).

> Login-freie Alternative: Die öffentlichen Community-Images
> `ghcr.io/wso2/api-platform/gateway-{controller,runtime}:2026.09.24` benötigen
> keinen Registry-Login. Dafür in `docker-compose.yaml` die beiden `image:`-Zeilen
> auf diese GHCR-Tags umstellen (Stand `2026.09.24`, älter als die privaten
> `2026.10.0.2`-Images).

## API deployen

Die Runtime startet leer; die API-Definition muss einmal beim Controller registriert werden.

Installation (einmalig): `ap` v0.9.3 für Linux/macOS von den
[WSO2-API-Platform-Releases](https://github.com/wso2/api-platform/releases/tag/ap/v0.9.3)
herunterladen (`ap-*-v0.9.3.zip`), entpacken und ins `PATH` legen (z. B. `~/.local/bin`).

Warten, bis der Controller bereit ist, dann Gateway registrieren und die API anwenden:

```bash
# Controller-Liste ist zuerst leer: {"apis":[],"count":0,"status":"success"}
curl -s http://localhost:9090/api/management/v1/rest-apis

ap gateway add --display-name local --server http://localhost:9090 --admin-server http://localhost:9094 --no-interactive
ap gateway use --display-name local

ap gateway apply --file api/soap-weather-api.yaml
```

Erwartete Ausgabe von `apply`: `RestApi applied/updated successfully` (beim ersten
Anwenden `applied`, beim erneuten Anwenden `updated`), `ID: soap-weather-api-v1.0`,
`State: deployed`. Kontrolle:

```bash
ap gateway rest-api list
```

> Nach einem Runtime-Start dauert es ca. 35–40 Sekunden, bis Envoy die Listener
> initialisiert hat. Ein Request vorher schlägt fehl — einfach kurz warten und erneut testen.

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

## Tracing (OpenTelemetry)

Der Gateway exportiert OTLP-Spans (Router/Envoy und Policy-Engine) an den
OpenTelemetry-Collector unter `otel-collector:4317`; der Collector leitet sie
per OTLP an Jaeger (`jaeger:4317`) weiter. Gesteuert wird das in `configs/config.toml`:

```toml
[tracing]
enabled = true
endpoint = "otel-collector:4317"
sampling_rate = 1.0
```

`sampling_rate` setzt den Anteil aufgezeichneter Traces (1.0 = alle), `endpoint`
ist der OTLP-gRPC-Empfänger des Collectors. Jaeger läuft im Stack als
`jaegertracing/all-in-one` und zeigt die Spans in der UI unter
`http://localhost:16686`. Die Collector-Konfiguration liegt in
`otel-collector-config.yaml`.

Stack starten (`docker compose up -d`), Jaeger-UI unter
`http://localhost:16686` öffnen und wie oben die API deployen. Dann den
SOAP-Request senden, optional mit einem Aufrufer-Trace:

```bash
curl -sS -X POST http://localhost:8080/soap-weather/v1.0/weather \
  -H "Content-Type: text/xml" \
  -H "traceparent: 00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01" \
  -d '<?xml version="1.0"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/">
  <soapenv:Body>
    <ws:GetWeather xmlns:ws="http://example.com/weather">
      <ws:City>St. Gallen</ws:City>
    </ws:GetWeather>
  </soapenv:Body>
</soapenv:Envelope>'
```

Kontrolle:

```bash
docker compose logs mock-soap    # zeigt "traceparent: 00-0af7651916cd43dd8448eb211c80319c-..."
curl -s http://localhost:16686/api/services
curl -s http://localhost:16686/api/traces/0af7651916cd43dd8448eb211c80319c
```

Der Trace ist in Jaeger über die Trace-ID `0af7651916cd43dd8448eb211c80319c`
oder über den Service-Namen auffindbar.

### Trace ohne traceparent finden

Sendet der Client keinen `traceparent`-Header, erzeugt das Gateway selbst eine neue
128-Bit-Trace-ID und reicht sie als `traceparent` an den Upstream weiter. Die ID lässt
sich aus dem `mock-soap`-Log holen:

```bash
docker compose logs mock-soap | grep traceparent | tail -1
```

Die Ausgabe zeigt `traceparent: 00-<trace-id>-<span-id>-01`. Mit der `<trace-id>`
den Trace öffnen:

```bash
curl -s "http://localhost:16686/api/traces/<trace-id>"
```

Alternativ in der Jaeger-UI `http://localhost:16686/trace/<trace-id>` aufrufen oder in
der UI unter `http://localhost:16686` den Service `router` (oder `policy-engine`)
auswählen und über "Find Traces" suchen.

> Hinweis zum Warm-up: Der erste Request nach einem Start der `gateway-runtime`
> kann nur Router-Spans enthalten, weil der erste OTLP-Export der Policy-Engine in
> ein Timeout (`DeadlineExceeded`, ca. 10 s) läuft. Danach zeigt ein weiterer
> Request Router- und Policy-Engine-Spans im Trace; für die volle Span-Ausbeute
> also denselben Request nach kurzer Wartezeit erneut senden.
>
> Derselbe Warm-up-Hinweis gilt auch für die unten beschriebenen
> OTel-Analytics-Logs.

## Analytics (OpenTelemetry)

Zusätzlich zum Tracing kann die Runtime Analytics-Logs als OTLP-Log-Records
exportieren. In `configs/config.toml` ist das aktiviert:

```toml
[analytics]
enabled = true
enabled_publishers = ["otel"]

[analytics.publishers.otel]
endpoint = "http://otel-collector:4318/v1/logs"
allow_insecure_transport = true
service_name = "gateway-runtime"
```

Endpunkt ist der OTLP-HTTP-Empfänger des Collectors (`otel-collector:4318`).
Der Collector exportiert Logs im aktuellen Setup an den `debug`-Exporter;
die Record-Daten (inklusive Request-Daten) sind darum direkt in den
Collector-Logs sichtbar:

```bash
docker compose logs otel-collector
```

Der Collector ist der zentrale Austauschpunkt für Backends und UIs: Traces,
Logs und Metrics sind getrennte Pipelines (`service.pipelines` in
`otel-collector-config.yaml`). Statt des `debug`-Exporters lassen sich dort
zum Beispiel Loki oder Elastic für Logs, Prometheus/Grafana für Metrics
oder weitere OTLP-Backends für Traces ergänzen, ohne die Gateway-Konfiguration
oder die Anwendung anzupassen. Jaeger bleibt als UI für Traces erhalten.

## Dateien

| Datei | Inhalt |
|---|---|
| `docker-compose.yaml` | Gateway (Controller + Runtime) + Mock-SOAP + OTel-Collector + Jaeger |
| `otel-collector-config.yaml` | OTel-Collector-Konfiguration (OTLP-Receiver, Batch-Processor, Jaeger- und Debug-Exporter) |
| `api/soap-weather-api.yaml` | RestApi-Definition (Kontext `/soap-weather/$version`, Upstream `http://mock-soap:8080`) |
| `mock-soap/server.py` | Mock SOAP-Backend (antwortet auf jeden POST mit SOAP-XML) |
| `configs/config.toml` | Gateway-Konfiguration (Basic Auth deaktiviert, Tracing und OTel-Analytics aktiviert) |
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
setzen und Benutzer samt bcrypt-Hash in `config.toml` hinterlegen — dann braucht auch der
Deploy-`curl` die Option `-u admin:<passwort>`.
