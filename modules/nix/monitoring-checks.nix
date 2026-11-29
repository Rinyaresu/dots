{ config, ... }:
let
  monitoring = config.flake.modules.nixos.homelabMonitoring;
  ordis = config.flake.nixosConfigurations.ordis.config;
in
{
  perSystem = { pkgs, lib, ... }: {
    checks.monitoring-disabled =
      assert !ordis.services.homelabMonitoring.enable;
      assert !ordis.services.prometheus.enable && !ordis.services.grafana.enable;
      pkgs.runCommand "ordis-monitoring-disabled" { } "touch $out";
    checks.monitoring-edge-and-smart =
      let
        fixture = config.flake.nixosConfigurations.ordis.extendModules {
          modules = [
            {
              services.homelabMonitoring = {
                enable = true;
                tunnel = {
                  id = "00000000-0000-4000-8000-000000000001";
                  team = "fixture-team";
                  audience = lib.concatStrings (lib.replicate 64 "a");
                  credentialsFile = "/run/fixture/tunnel.json";
                };
              };
            }
          ];
        };
        exec = fixture.config.systemd.services.grafana-cloudflared.serviceConfig.ExecStart;
        file = builtins.appendContext (builtins.elemAt (builtins.match ".* --config=([^ ]+) .*" exec) 0) (
          builtins.getContext exec
        );
        smart = ../server/monitoring/smart-metrics.jq;
      in
      pkgs.runCommand "monitoring-edge-and-smart"
        {
          nativeBuildInputs = [
            pkgs.cloudflared
            pkgs.jq
            pkgs.prometheus.cli
          ];
        }
        ''
          cloudflared tunnel --config=${file} ingress validate
          jq -e '
            .ingress[0] | .hostname == "grafana.rinyaresu.dev" and
            .service == "http://127.0.0.1:3000" and .originRequest.access == {
              required: true, teamName: "fixture-team", audTag: [("a" * 64)]
            }' ${file}
          jq -e '.ingress[1].service == "http_status:404" and (.ingress | length == 2)' ${file}
          printf '%s\n' '{"serial_number":"private-serial","model_name":"private-model","wwn":{"id":111},"smart_status":{"passed":false},"temperature":{"current":36}}' |
            jq -rs -f ${smart} > output
          diff -u - output <<'EOF'
          homelab_smart_sample_available 1
          homelab_smart_passed 0
          homelab_smart_temperature_celsius 36
          EOF
          printf '%s\n' '{"smartctl":{"messages":[{"string":"standby"}]}}' | jq -rs -f ${smart} | grep -Fx 'homelab_smart_sample_available 0'
          cp ${../server/monitoring/suda-alerts.yml} suda-alerts.yml
          cp ${../server/monitoring/suda-alerts.test.yml} suda-alerts.test.yml
          promtool test rules suda-alerts.test.yml
          touch $out
        '';
    packages.monitoring-runtime = pkgs.testers.runNixOSTest {
      name = "homelab-monitoring";
      nodes = {
        ordis = { ... }: {
          imports = [ monitoring ];
          services.homelabMonitoring = {
            enable = true;
            lanInterface = "lo";
            smartDevice = "/dev/null";
            adminPasswordFile = "/run/test-grafana-admin";
            grafanaSecretKeyFile = "/run/test-grafana-key";
            discordWebhookFile = "/run/test-discord-webhook";
          };
          systemd.tmpfiles.rules = [
            "f /run/test-grafana-admin 0600 root root - vm-only-password"
            "f /run/test-grafana-key 0600 root root - vm-only-key-never-for-production"
            "f /run/test-discord-webhook 0600 root root - http://127.0.0.1:18000/fixture"
          ];
          systemd.services = {
            webhook-fixture = {
              wantedBy = [ "multi-user.target" ];
              serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "fixture-webhook.py" ''
                from http.server import BaseHTTPRequestHandler, HTTPServer
                import json
                from pathlib import Path
                class Webhook(BaseHTTPRequestHandler):
                    def do_POST(self):
                        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                        assert self.path.startswith("/fixture")
                        assert body.get("embeds") or body.get("content")
                        Path("/run/fixture-received").write_text(json.dumps(body))
                        self.send_response(204)
                        self.end_headers()
                HTTPServer(("127.0.0.1", 18000), Webhook).serve_forever()
              ''}";
            };
          }
          //
            lib.mapAttrs
              (_: port: {
                wantedBy = [ "multi-user.target" ];
                serviceConfig.ExecStart = "${lib.getExe pkgs.dnsmasq} --keep-in-foreground --port=${toString port} --listen-address=127.0.0.1 --bind-interfaces --no-resolv --no-hosts --address=/example.org/192.0.2.10 --pid-file=";
              })
              {
                pihole-ftl = 53;
                dnscrypt-proxy = 5053;
              };
          virtualisation.memorySize = 2048;
        };
        client = { ... }: { };
      };
      testScript = ''
        import json
        import shlex

        start_all()
        ordis.wait_for_unit("pihole-ftl.service")
        ordis.wait_for_unit("dnscrypt-proxy.service")
        ordis.wait_for_unit("prometheus.service")
        ordis.wait_for_unit("grafana.service")
        ordis.wait_until_succeeds("curl -fsS http://127.0.0.1:3000/api/health | grep -q '\"database\": \"ok\"'")
        ordis.wait_until_succeeds("curl -fsS -u admin:vm-only-password http://127.0.0.1:3000/api/dashboards/uid/ordis-homelab | grep -q ordis-homelab")
        for job in ["pihole-dns", "dnscrypt-dns"]:
            expr = shlex.quote(f'query=probe_success{{job="{job}"}} == 1')
            ordis.wait_until_succeeds(f'curl -fsSG --data-urlencode {expr} http://127.0.0.1:9090/api/v1/query | grep -q {job}')
        node_metrics = ordis.succeed("curl -fsS http://127.0.0.1:9100/metrics")
        assert 'node_systemd_unit_state{name="pihole-ftl.service",state="active"' in node_metrics
        assert 'node_memory_MemAvailable_bytes ' in node_metrics and 'node_network_info' not in node_metrics
        ordis.succeed("systemctl start homelab-smart.service")
        ordis.succeed("curl -fsS http://127.0.0.1:9100/metrics | grep -Fx 'homelab_smart_sample_available 0'")
        assert 'node_network_receive_bytes_total{device="lo"}' in node_metrics
        assert all('device="lo"' in line for line in node_metrics.splitlines() if line.startswith('node_network_'))
        ordis.wait_until_succeeds("curl -fsSG --data-urlencode 'query=node_network_transmit_bytes_total' http://127.0.0.1:9090/api/v1/query | grep -q node_network_transmit_bytes_total")
        ordis.fail("curl -fsSG --data-urlencode 'query=node_network_receive_packets_total' http://127.0.0.1:9090/api/v1/query | grep -q node_network_receive_packets_total")
        expr = shlex.quote('query=prometheus_tsdb_head_series > 0')
        ordis.wait_until_succeeds(f'curl -fsSG --data-urlencode {expr} http://127.0.0.1:9090/api/v1/query | grep -q prometheus_tsdb_head_series')
        flags = json.loads(ordis.succeed("curl -fsS http://127.0.0.1:9090/api/v1/status/flags"))["data"]
        assert flags["storage.tsdb.retention.time"] == "30d", flags["storage.tsdb.retention.time"]
        assert flags["storage.tsdb.retention.size"] in ("4GB", "4GiB", "4000000000", "4294967296"), flags["storage.tsdb.retention.size"]
        ordis.succeed("ss -Hlnpt | awk '$4 ~ /:(3000|9090|9100|9115)$/ && $4 !~ /^127[.]0[.]0[.]1:/ {found=1} END {exit found}'")
        for field in ["MemoryMax=1073741824", "MemoryHigh=805306368", "CPUWeight=20", "IOWeight=20"]:
            ordis.succeed(f"systemctl show monitoring.slice -p MemoryMax -p MemoryHigh -p CPUWeight -p IOWeight | grep -Fx {field}")
        series = int(json.loads(ordis.succeed(f'curl -fsSG --data-urlencode {expr} http://127.0.0.1:9090/api/v1/query'))["data"]["result"][0]["value"][1])
        assert 0 < series < 10000, series
        print(f"Fixture active series: {series}")
        ordis.wait_for_unit("alertmanager.service")
        start = ordis.succeed('date -u -d "1 minute ago" +%FT%TZ').strip()
        end = ordis.succeed('date -u -d "10 minutes" +%FT%TZ').strip()
        alert = shlex.quote(json.dumps([{"labels": {"alertname": "FixtureAlert"}, "annotations": {"summary": "Fixture alert only"}, "startsAt": start, "endsAt": end}]))
        ordis.succeed(f"curl -fsS -H 'Content-Type: application/json' -d {alert} http://127.0.0.1:9093/api/v2/alerts")
        try:
            ordis.wait_until_succeeds("grep -F 'Fixture alert only' /run/fixture-received", timeout=60)
        except Exception:
            print(ordis.succeed("curl -fsS http://127.0.0.1:9093/api/v2/alerts; journalctl -u alertmanager -u webhook-fixture --no-pager -n 30"))
            raise
        for port in [3000, 9090, 9093, 9100, 9115]:
            client.fail(f"curl -fsS --connect-timeout 1 http://ordis:{port}/")
      '';
    };
  };
}
