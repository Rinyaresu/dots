{
  flake.modules.nixos.homelabMonitoring =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.homelabMonitoring;
      host = "127.0.0.1";
      datasource = {
        type = "prometheus";
        uid = "homelab-prometheus";
      };
      localJob = job_name: port: {
        inherit job_name;
        static_configs = [ { targets = [ "${host}:${toString port}" ]; } ];
      };
      dnsJob = { job_name, target }: {
        inherit job_name;
        metrics_path = "/probe";
        params.module = [ "dns_health" ];
        static_configs = [ { targets = [ "${host}:9115" ]; } ];
        relabel_configs = [
          {
            target_label = "__param_target";
            replacement = target;
          }
        ];
      };
      dnsJobs = [
        {
          job_name = "pihole-dns";
          target = "${host}:53";
        }
        {
          job_name = "dnscrypt-dns";
          target = "${host}:5053";
        }
      ];
      tunnelConfig = pkgs.writeText "grafana-cloudflared.json" (
        builtins.toJSON {
          tunnel = cfg.tunnel.id;
          credentials-file = "/run/credentials/grafana-cloudflared.service/tunnel.json";
          ingress = [
            {
              hostname = "grafana.rinyaresu.dev";
              service = "http://${host}:3000";
              originRequest.access = {
                required = true;
                teamName = cfg.tunnel.team;
                audTag = [ cfg.tunnel.audience ];
              };
            }
            { service = "http_status:404"; }
          ];
        }
      );
      panels = [
        {
          title = "DNS probes";
          expr = ''probe_success{job=~"pihole-dns|dnscrypt-dns"}'';
        }
        {
          title = "DNS latency (s)";
          expr = ''probe_duration_seconds{job=~"pihole-dns|dnscrypt-dns"}'';
        }
        {
          title = "Available memory (bytes)";
          expr = "node_memory_MemAvailable_bytes";
        }
        {
          title = "Root filesystem available (bytes)";
          expr = ''node_filesystem_avail_bytes{mountpoint="/"}'';
        }
        {
          title = "CPU busy ratio";
          expr = ''1 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m]))'';
        }
        {
          title = "Critical units active";
          expr = ''node_systemd_unit_state{state="active"}'';
        }
        {
          title = "Host and drive temperatures (°C)";
          expr = ''{__name__=~"node_hwmon_temp_celsius|homelab_smart_temperature_celsius"}'';
        }
        {
          title = "Drive SMART passed (1 = yes)";
          expr = "homelab_smart_passed";
        }
        {
          title = "Drive SMART sample available";
          expr = "homelab_smart_sample_available";
        }
        {
          title = "LAN RX (bytes/s)";
          expr = "rate(node_network_receive_bytes_total[5m])";
        }
        {
          title = "LAN TX (bytes/s)";
          expr = "rate(node_network_transmit_bytes_total[5m])";
        }
        {
          title = "Active Prometheus series";
          expr = "prometheus_tsdb_head_series";
        }
        {
          title = "Prometheus storage (bytes)";
          expr = "prometheus_tsdb_storage_blocks_bytes + prometheus_tsdb_wal_storage_size_bytes + prometheus_tsdb_head_chunks_storage_size_bytes";
        }
      ];
      dashboard = pkgs.writeTextDir "homelab.json" (
        builtins.toJSON {
          uid = "ordis-homelab";
          title = "Ordis · Homelab";
          schemaVersion = 39;
          time = {
            from = "now-6h";
            to = "now";
          };
          panels = lib.imap0 (i: { title, expr }: {
            inherit title datasource;
            id = i + 1;
            type = "timeseries";
            gridPos = {
              h = 8;
              w = 12;
              x = 12 * lib.mod i 2;
              y = 8 * builtins.div i 2;
            };
            targets = [
              {
                inherit expr datasource;
                refId = "A";
              }
            ];
          }) panels;
        }
      );
      yaml = pkgs.formats.yaml { };
      alertRules = yaml.generate "homelab-alerts.yaml" {
        groups = [
          {
            name = "homelab";
            rules = [
              {
                alert = "HomelabScrapeFailed";
                expr = ''up{job!~"suda|suda-tunnel"} == 0'';
                for = "3m";
                annotations.summary = "Monitoring scrape failed. Check the job in Grafana.";
              }
              {
                alert = "HomelabDNSProbeFailed";
                expr = "probe_success == 0";
                for = "3m";
                annotations.summary = "DNS probe failed. Check the resolver in Grafana.";
              }
              {
                alert = "HomelabStorageBudgetNear";
                expr = "prometheus_tsdb_storage_blocks_bytes + prometheus_tsdb_wal_storage_size_bytes + prometheus_tsdb_head_chunks_storage_size_bytes > 4500000000";
                for = "5m";
                annotations.summary = "Prometheus is approaching the 5 GB storage budget.";
              }
              {
                alert = "HomelabDiskFreeLow";
                expr = ''node_filesystem_avail_bytes{mountpoint="/"} < 5000000000'';
                for = "5m";
                annotations.summary = "The root filesystem has less than 5 GB available.";
              }
            ];
          }
        ];
      };
    in
    {
      options.services.homelabMonitoring = {
        enable = lib.mkEnableOption "local homelab monitoring";
        adminPasswordFile = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/homelab-monitoring-secrets/grafana-admin";
          description = "Absolute runtime path to the Grafana bootstrap password.";
        };
        grafanaSecretKeyFile = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/homelab-monitoring-secrets/grafana-secret-key";
          description = "Absolute runtime path to Grafana's stable database encryption key.";
        };
        tunnel = lib.mkOption {
          default = null;
          description = "Dedicated locally managed tunnel. Set only after the Grafana hostname is protected by Access.";
          type = lib.types.nullOr (
            lib.types.submodule {
              options = {
                id = lib.mkOption { type = lib.types.strMatching "[0-9a-f-]{36}"; };
                credentialsFile = lib.mkOption { type = lib.types.strMatching "/.*"; };
                team = lib.mkOption { type = lib.types.strMatching "[a-z0-9][a-z0-9-]*"; };
                audience = lib.mkOption { type = lib.types.strMatching "[0-9a-f]{64}"; };
              };
            }
          );
        };
        lanInterface = lib.mkOption {
          type = lib.types.strMatching "[a-zA-Z0-9_-]+";
          default = "eno1";
          description = "Only this interface contributes aggregate RX/TX byte counters.";
        };
        smartDevice = lib.mkOption {
          type = lib.types.nullOr (lib.types.strMatching "/dev/[a-zA-Z0-9/._:+-]+");
          default = null;
          description = "Verified whole drive to query read-only. Null disables SMART; never scans devices.";
        };
        sudaAlerts.enable = lib.mkEnableOption "persistent Suda health alerts (with its local scrape jobs)";
        discordWebhookFile = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Absolute runtime path to the Discord alert webhook. Null disables delivery.";
        };
      };
      config = lib.mkIf cfg.enable {
        services.grafana = {
          enable = true;
          settings = {
            server = {
              http_addr = host;
              http_port = 3000;
              domain = "grafana.rinyaresu.dev";
              root_url = "https://grafana.rinyaresu.dev/";
            };
            database.type = "sqlite3";
            security = {
              admin_password = "$__file{/run/credentials/grafana.service/admin}";
              secret_key = "$__file{/run/credentials/grafana.service/secret-key}";
              cookie_secure = true;
            };
            analytics = {
              reporting_enabled = false;
              check_for_updates = false;
              check_for_plugin_updates = false;
              feedback_links_enabled = false;
            };
            plugins = {
              preinstall_disabled = true;
              public_key_retrieval_disabled = true;
            };
            users.allow_sign_up = false;
            "auth.anonymous".enabled = false;
          };
          provision = {
            enable = true;
            datasources.settings.datasources = [
              (
                datasource
                // {
                  name = "Homelab Prometheus";
                  access = "proxy";
                  url = "http://${host}:9090";
                  isDefault = true;
                  editable = false;
                }
              )
            ];
            dashboards.settings.providers = [
              {
                name = "homelab";
                allowUiUpdates = false;
                options.path = dashboard;
              }
            ];
          };
        };
        services.prometheus = {
          enable = true;
          listenAddress = host;
          globalConfig = {
            scrape_interval = "30s";
            scrape_timeout = "5s";
            evaluation_interval = "30s";
          };
          retentionTime = "30d";
          extraFlags = [ "--storage.tsdb.retention.size=4GB" ];
          ruleFiles = [ alertRules ] ++ lib.optional cfg.sudaAlerts.enable ./suda-alerts.yml;
          scrapeConfigs = [
            (localJob "prometheus" 9090)
            (
              (localJob "node" 9100)
              // {
                metric_relabel_configs = [
                  {
                    source_labels = [ "__name__" ];
                    regex = "node_network_(receive|transmit)_bytes_total|node_(cpu|filesystem|load|memory|systemd).*|node_disk_(io|read|written|write|discard|flush).*|node_hwmon_temp_celsius|homelab_smart_.*";
                    action = "keep";
                  }
                ];
              }
            )
          ]
          ++ map dnsJob dnsJobs;
          alertmanagers = lib.optional (cfg.discordWebhookFile != null) {
            static_configs = [ { targets = [ "${host}:9093" ]; } ];
          };
          alertmanager = lib.mkIf (cfg.discordWebhookFile != null) {
            enable = true;
            listenAddress = host;
            extraFlags = [ "--cluster.listen-address=" ];
            configuration = {
              route = {
                receiver = "discord";
                group_by = [ "alertname" ];
                group_wait = "30s";
                group_interval = "10m";
                repeat_interval = "6h";
              };
              receivers = [
                {
                  name = "discord";
                  discord_configs = [
                    {
                      webhook_url_file = "/run/credentials/alertmanager.service/webhook";
                      title = "Ordis monitoring";
                      message = ''{{ range .Alerts }}{{ .Annotations.summary }}{{ "\n" }}{{ end }}'';
                    }
                  ];
                }
              ];
            };
          };
          exporters = {
            node = {
              enable = true;
              listenAddress = host;
              enabledCollectors = [
                "cpu"
                "diskstats"
                "filesystem"
                "hwmon"
                "loadavg"
                "meminfo"
                "netdev"
                "systemd"
              ]
              ++ lib.optional (cfg.smartDevice != null) "textfile";
              extraFlags = [
                "--collector.disable-defaults"
                "--path.udev.data=/run/homelab-monitoring-no-udev"
                "--no-collector.netdev.address-info"
                "--no-collector.netdev.label-ifalias"
                "--collector.netdev.device-include=^${cfg.lanInterface}$"
                "--collector.filesystem.mount-points-include=^/$"
                "--collector.systemd.unit-include=(pihole-ftl|dnscrypt-proxy|sshd|tailscaled)\\.service"
              ]
              ++ lib.optional (cfg.smartDevice != null) "--collector.textfile.directory=/run/homelab-smart";
            };
            blackbox = {
              enable = true;
              listenAddress = host;
              configFile = yaml.generate "homelab-probes.yml" {
                modules.dns_health = {
                  prober = "dns";
                  timeout = "4s";
                  dns = {
                    query_name = "example.org";
                    query_type = "A";
                    preferred_ip_protocol = "ip4";
                    ip_protocol_fallback = false;
                    valid_rcodes = [ "NOERROR" ];
                  };
                };
              };
            };
          };
        };
        systemd.slices.monitoring.sliceConfig = {
          CPUWeight = 20;
          IOWeight = 20;
          MemoryHigh = "768M";
          MemoryMax = "1G";
        };
        systemd.tmpfiles.rules = lib.optional (
          cfg.smartDevice != null
        ) "d /run/homelab-smart 0755 root root -";
        systemd.timers.homelab-smart = lib.mkIf (cfg.smartDevice != null) {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1m";
            OnUnitInactiveSec = "5m";
          };
        };
        systemd.services =
          lib.genAttrs [ "prometheus" "prometheus-node-exporter" "prometheus-blackbox-exporter" ] (_: {
            serviceConfig.Slice = "monitoring.slice";
          })
          // lib.optionalAttrs (cfg.tunnel != null) {
            grafana-cloudflared = {
              wantedBy = [ "multi-user.target" ];
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              serviceConfig = {
                ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --config=${tunnelConfig} --metrics=127.0.0.1:0 --no-autoupdate run";
                LoadCredential = "tunnel.json:${cfg.tunnel.credentialsFile}";
                DynamicUser = true;
                NoNewPrivileges = true;
                Restart = "on-failure";
                Slice = "monitoring.slice";
              };
            };
          }
          // {
            homelab-smart = lib.mkIf (cfg.smartDevice != null) {
              serviceConfig = {
                Type = "oneshot";
                RuntimeDirectory = "homelab-smart";
                RuntimeDirectoryMode = "0755";
                RuntimeDirectoryPreserve = true;
                TimeoutStartSec = "20s";
                ProtectSystem = "strict";
                ProtectHome = true;
                PrivateNetwork = true;
                DevicePolicy = "closed";
                DeviceAllow = "${cfg.smartDevice} r";
                NoNewPrivileges = true;
                Slice = "monitoring.slice";
              };
              script = ''
                cd /run/homelab-smart
                umask 022
                { ${pkgs.smartmontools}/bin/smartctl -H -A -j -n standby ${lib.escapeShellArg cfg.smartDevice} 2>/dev/null || true; } |
                  ${pkgs.jq}/bin/jq -rs -f ${./smart-metrics.jq} > smart.tmp
                mv -f smart.tmp smart.prom
              '';
            };
            grafana.serviceConfig = {
              Slice = "monitoring.slice";
              LoadCredential = [
                "admin:${cfg.adminPasswordFile}"
                "secret-key:${cfg.grafanaSecretKeyFile}"
              ];
            };
            alertmanager = lib.mkIf (cfg.discordWebhookFile != null) {
              serviceConfig = {
                Slice = "monitoring.slice";
                LoadCredential = "webhook:${cfg.discordWebhookFile}";
              };
            };
          };
      };
    };
}
