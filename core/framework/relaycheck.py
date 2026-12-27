from pathlib import Path


def _existing_directory(path) -> bool:
    if path is None:
        return False
    text = str(path).strip()
    if not text:
        return False
    try:
        return Path(text).is_dir()
    except OSError:
        return False


def verify_relay(environ, home, system_root="/") -> list[str]:
    issues: list[str] = []
    relay_toml = environ.get("HERMES_NEMO_RELAY_PLUGINS_TOML", "")
    if relay_toml.strip():
        issues.append("relay_toml_env")
    for name, value in environ.items():
        if name.startswith("OTEL_EXPORTER_OTLP_") and name.endswith("ENDPOINT"):
            if value.strip():
                issues.append("otlp_endpoint:" + name)
    if environ.get("OTEL_SDK_DISABLED", "").strip().lower() != "true":
        issues.append("otel_sdk_not_disabled")
    candidates = []
    if not _existing_directory(home):
        issues.append("home_missing")
    else:
        home_path = Path(str(home).strip())
        candidates.append(home_path / ".config" / "nemo-relay" / "plugins.toml")
    xdg = environ.get("XDG_CONFIG_HOME", "")
    if xdg.strip():
        candidates.append(Path(xdg) / "nemo-relay" / "plugins.toml")
    if not _existing_directory(system_root):
        issues.append("system_root_missing")
    else:
        candidates.append(Path(str(system_root).strip()) / "etc" / "nemo-relay" / "plugins.toml")
    for path in candidates:
        if path.exists():
            issues.append("relay_plugins_file:" + str(path))
    return sorted(set(issues))
