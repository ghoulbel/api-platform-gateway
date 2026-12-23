"""Mock SOAP backend for the API Platform Gateway demo.

Accepts any POST and answers with a SOAP 1.1 envelope. If the request contains a
<...City>...</City> element its value is echoed back, otherwise "St. Gallen" is used.
"""
import re
from http.server import BaseHTTPRequestHandler, HTTPServer

TEMPLATE = """<?xml version="1.0" encoding="UTF-8"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/"
                  xmlns:ws="http://example.com/weather">
  <soapenv:Body>
    <ws:GetWeatherResponse>
      <ws:City>{city}</ws:City>
      <ws:Temperature>3.1</ws:Temperature>
      <ws:Condition>Partly cloudy</ws:Condition>
    </ws:GetWeatherResponse>
  </soapenv:Body>
</soapenv:Envelope>
"""


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        print("[mock-soap] traceparent: %s" % self.headers.get("traceparent"), flush=True)
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length).decode("utf-8", errors="replace")
        match = re.search(r"<(?:[A-Za-z0-9]+:)?City>([^<]+)<", body)
        city = match.group(1) if match else "St. Gallen"
        payload = TEMPLATE.format(city=city).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/xml; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_message(self, fmt, *args):
        print("[mock-soap] " + fmt % args, flush=True)


if __name__ == "__main__":
    print("[mock-soap] listening on 0.0.0.0:8080", flush=True)
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
