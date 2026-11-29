# Emit only explicitly allowed numbers; never emit smartctl diagnostics or device identity.
def emit($name; $value): "\($name) \($value)";
(.[0] // {}) as $report |
if ($report.smart_status.passed | type) == "boolean" then
  emit("homelab_smart_sample_available"; 1),
  emit("homelab_smart_passed"; if $report.smart_status.passed then 1 else 0 end),
  ($report.temperature.current | select(type == "number" and . >= -40 and . <= 150) |
    emit("homelab_smart_temperature_celsius"; .))
else emit("homelab_smart_sample_available"; 0)
end
