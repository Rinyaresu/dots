{ interface, address }:
{ lib, pkgs, ... }:
{
  # FTL tries its optional HTTPS bind only at startup. Wait for this address,
  # not internet connectivity or the readiness of unrelated interfaces.
  systemd.services.pihole-lan-ipv4 = {
    description = "Wait briefly for the Pi-hole HTTPS bind address";
    wantedBy = [ "pihole-ftl.service" ];
    before = [ "pihole-ftl.service" ];
    # This unit has no auto-restart; FTL's own start limit still applies.
    startLimitIntervalSec = 0;
    path = [ pkgs.iproute2 ];
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "20s";
    };
    script = ''
      for ((attempt = 0; attempt < 60; attempt++)); do
        if [[ -n $(ip -4 -o address show dev ${lib.escapeShellArg interface} to ${lib.escapeShellArg "${address}/32"} 2>/dev/null) ]]; then
          exit 0
        fi
        sleep 0.25
      done
      echo 'Pi-hole LAN IPv4 not ready; allowing DNS and loopback startup' >&2
    '';
  };
}
