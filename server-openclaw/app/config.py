import ipaddress
import os
from dataclasses import dataclass, field
from typing import Dict, Optional


def _env_bool(name: str, default: bool) -> bool:
    raw = os.getenv(name)
    if raw is None:
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


def _parse_device_agents(raw: Optional[str]) -> Dict[str, str]:
    mapping: Dict[str, str] = {}
    if not raw:
        return mapping
    for entry in raw.split(","):
        item = entry.strip()
        if not item or "=" not in item:
            continue
        mac, agent = item.split("=", 1)
        mac_norm = mac.strip().lower()
        agent_norm = agent.strip()
        if mac_norm and agent_norm:
            mapping[mac_norm] = agent_norm
    return mapping


@dataclass(frozen=True)
class Settings:
    openclaw_gateway_url: str
    openclaw_gateway_token: str
    openclaw_agent_id: str
    openclaw_device_agents: Dict[str, str]
    openclaw_inject_robot_context: bool
    stackchan_bridge_token: str
    public_domain: str
    lan_host: str
    port: int
    whisper_model: str
    whisper_model_dir: str
    piper_model_path: str
    data_dir: str
    firmware_dir: str
    ota_public_base_url: str
    ota_prefer_lan: bool
    allow_lan_bypass: bool
    trust_proxy_headers: bool
    xiaozhi_prefer_lan_ws: bool
    openclaw_turn_timeout: float
    vad_rms_threshold: int
    vad_silence_sec: float
    vad_max_sec: float
    vad_grace_sec: float
    vad_min_speech_frames: int

    def resolve_agent_id(self, device_id: Optional[str]) -> str:
        if device_id:
            mapped = self.openclaw_device_agents.get(device_id.strip().lower())
            if mapped:
                return mapped
        return self.openclaw_agent_id


def load_settings() -> Settings:
    agent_id = os.getenv("OPENCLAW_AGENT_ID", "main").strip() or "main"
    data_dir = os.getenv("DATA_DIR", "/app/data").strip()
    firmware_dir = os.getenv("FIRMWARE_DIR", "").strip() or os.path.join(data_dir, "firmware")
    xiaozhi_prefer_lan_ws = _env_bool("XIAOZHI_PREFER_LAN_WS", False)
    return Settings(
        openclaw_gateway_url=os.getenv("OPENCLAW_GATEWAY_URL", "ws://host.docker.internal:18789").strip(),
        openclaw_gateway_token=os.getenv("OPENCLAW_GATEWAY_TOKEN", "").strip(),
        openclaw_agent_id=agent_id,
        openclaw_device_agents=_parse_device_agents(os.getenv("OPENCLAW_DEVICE_AGENTS", "")),
        openclaw_inject_robot_context=_env_bool("OPENCLAW_INJECT_ROBOT_CONTEXT", agent_id == "main"),
        stackchan_bridge_token=os.getenv("STACKCHAN_BRIDGE_TOKEN", "").strip(),
        public_domain=os.getenv("PUBLIC_DOMAIN", "stackchan.example.com").strip(),
        lan_host=os.getenv("LAN_HOST", "192.168.1.100").strip(),
        port=int(os.getenv("PORT", "8765")),
        whisper_model=os.getenv("WHISPER_MODEL", "base.en").strip(),
        whisper_model_dir=os.getenv("WHISPER_MODEL_DIR", "/opt/models/whisper").strip(),
        piper_model_path=os.getenv("PIPER_MODEL_PATH", "/opt/models/piper/en_US-lessac-medium.onnx").strip(),
        data_dir=data_dir,
        firmware_dir=firmware_dir,
        ota_public_base_url=os.getenv("OTA_PUBLIC_BASE_URL", "").strip().rstrip("/"),
        ota_prefer_lan=_env_bool("OTA_PREFER_LAN", xiaozhi_prefer_lan_ws),
        allow_lan_bypass=_env_bool("ALLOW_LAN_BYPASS", True),
        trust_proxy_headers=_env_bool("TRUST_PROXY_HEADERS", False),
        xiaozhi_prefer_lan_ws=xiaozhi_prefer_lan_ws,
        openclaw_turn_timeout=float(os.getenv("OPENCLAW_TURN_TIMEOUT", "180.0")),
        vad_rms_threshold=int(os.getenv("STACKCHAN_VAD_RMS_THRESHOLD", "500")),
        vad_silence_sec=float(os.getenv("STACKCHAN_VAD_SILENCE_SEC", "1.2")),
        vad_max_sec=float(os.getenv("STACKCHAN_VAD_MAX_SEC", "15.0")),
        vad_grace_sec=float(os.getenv("STACKCHAN_VAD_GRACE_SEC", "0.35")),
        vad_min_speech_frames=int(os.getenv("STACKCHAN_VAD_MIN_SPEECH_FRAMES", "4")),
    )


def _extract_ip(
    client_host: Optional[str],
    x_forwarded_for: Optional[str],
    trust_proxy_headers: bool = False,
) -> Optional[str]:
    if trust_proxy_headers and x_forwarded_for:
        first = x_forwarded_for.split(",")[0].strip()
        if first:
            return first
    return client_host


def is_lan_or_local(
    client_host: Optional[str],
    x_forwarded_for: Optional[str] = None,
    trust_proxy_headers: bool = False,
) -> bool:
    ip_str = _extract_ip(client_host, x_forwarded_for, trust_proxy_headers=trust_proxy_headers)
    if not ip_str:
        return False
    try:
        ip_obj = ipaddress.ip_address(ip_str)
        return ip_obj.is_private or ip_obj.is_loopback
    except ValueError:
        return ip_str in {"localhost", "host.docker.internal"}


def is_authorized(
    settings: Settings,
    auth_header: Optional[str],
    query_token: Optional[str],
    client_host: Optional[str],
    x_forwarded_for: Optional[str] = None,
) -> bool:
    expected = settings.stackchan_bridge_token

    provided = None
    if auth_header:
        val = auth_header.strip()
        if val.lower().startswith("bearer "):
            provided = val[7:].strip()
        else:
            provided = val
    elif query_token:
        provided = query_token.strip()

    if expected and provided == expected:
        return True

    if settings.allow_lan_bypass and is_lan_or_local(
        client_host,
        x_forwarded_for,
        trust_proxy_headers=settings.trust_proxy_headers,
    ):
        if provided is None or provided == "":
            return True

    return False
