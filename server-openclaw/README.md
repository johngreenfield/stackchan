# StackChan OpenClaw Bridge (`server-openclaw`)

Self-hosted Python/FastAPI bridge for StackChan CoreS3 firmware (`0.1.0-openclaw`). Provides Whisper STT, Piper TTS, XiaoZhi WebSocket (`/xiaozhi/ws`), Avatar/Remote WebSocket (`/stackChan/ws`), Web Remote UI (`/`, `/remote/`), and self-hosted OTA firmware updates (`/xiaozhi/ota/`).

## Quick Start

1. Copy `.env.example` to `.env` and fill in your gateway/bridge tokens, `PUBLIC_DOMAIN`, and `LAN_HOST`.
2. Start the container:
   ```bash
   docker compose up -d --build
   ```
3. Check health and status:
   ```bash
   curl http://127.0.0.1:8765/health
   ```

## Publishing an OTA Update

Both StackChan firmware update paths—automatic check on AI Agent startup (`Ota::CheckVersion`) and manual check from **Setup -> About** (`Hal::updateFirmware`)—query `POST /xiaozhi/ota/` on this bridge and download the binary from `GET /xiaozhi/ota/firmware/{filename}`.

1. Build the new firmware with a bumped pure-numeric `PROJECT_VER` in `firmware/CMakeLists.txt` (for example `"0.1.1"` — `xiaozhi-esp32`'s `Ota::ParseVersion` only accepts dot-separated integers):
   ```bash
   cd firmware
   idf.py build
   ```
2. Copy `firmware/build/stack-chan.bin` into the bridge's firmware directory (defaults to `/app/data/firmware` inside the persistent `stackchan_data` Docker volume, overridable via `FIRMWARE_DIR`):
   ```bash
   docker compose exec stackchan-bridge mkdir -p /app/data/firmware
   docker cp firmware/build/stack-chan.bin stackchan-bridge:/app/data/firmware/stack-chan-0.1.1.bin
   ```
3. Write `manifest.json` in the same directory:
   ```json
   {
     "version": "0.1.1",
     "filename": "stack-chan-0.1.1.bin",
     "force": false
   }
   ```
   - Set `"force": true` to force an update (including downgrades or re-flashes); the bridge automatically omits `"force": 1` once the device reports the matching `application.version` to prevent update loops.
   - To stop serving updates, remove `manifest.json` (or the `.bin` file). The bridge cleanly returns its default non-updating response with no errors.
4. Confirm the bridge sees the release via `/api/status` (or `/health`):
   ```bash
   curl http://127.0.0.1:8765/health
   # Look for: "ota_available_version": "0.1.1"
   ```
5. Optional environment variables:
   - `FIRMWARE_DIR`: Override firmware directory (default: `<DATA_DIR>/firmware`).
   - `OTA_PREFER_LAN`: When `true` (defaults to `XIAOZHI_PREFER_LAN_WS`), serve plain `http://<LAN_HOST>:<PORT>/xiaozhi/ota/firmware/{filename}` to avoid TLS heap overhead on the ESP32-S3.
   - `OTA_PUBLIC_BASE_URL`: Explicit base URL (e.g. `https://stackchan.example.com`) used when not preferring LAN.
