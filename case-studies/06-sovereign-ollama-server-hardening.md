# Case Study 06 — Sovereign Local LLM (Ollama) & HITL Server Hardening

## Problem

A self-hosted AI workflow backend running Ollama on a single Linux VPS had two high-risk operational issues:
1. Ollama listened on `0.0.0.0:11434` during initial setup, exposing unauthenticated model inference and model-pull endpoints to the public interface if a firewall rule drifted.
2. Inference spikes from large prompts consumed all available RAM, triggering the Linux OOM killer against the co-located CRM database and Nginx reverse proxy.

## Action

1. **Bound Ollama strictly to loopback** via a systemd drop-in override (`/etc/systemd/system/ollama.service.d/override.conf`):
   ```ini
   [Service]
   Environment="OLLAMA_HOST=127.0.0.1:11434"
   Environment="OLLAMA_NUM_PARALLEL=2"
   Environment="OLLAMA_MAX_LOADED_MODELS=1"
   MemoryHigh=12G
   MemoryMax=14G
   OOMScoreAdjust=500
   ```
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl restart ollama
   ```
2. **Locked down host firewall (UFW)** to allow only SSH (key-only), HTTP/HTTPS, and deny external access to `11434` and internal app ports:
   ```bash
   sudo ufw default deny incoming
   sudo ufw default allow outgoing
   sudo ufw allow 22/tcp
   sudo ufw allow 80/tcp
   sudo ufw allow 443/tcp
   sudo ufw deny 11434/tcp
   sudo ufw enable
   ```
3. **Placed Nginx + server-side API key auth in front of the FastAPI orchestrator** (with per-IP rate limiting and `client_max_body_size 10m`) so no external client can hit Ollama directly and every outbound action remains behind a Human-in-the-Loop (HITL) approval gate.
4. **Added an automated preflight check** ([`scripts/preflight-ops-check.sh`](../scripts/preflight-ops-check.sh)) run before every release to verify loopback binding, SSH hardening, disk headroom, and backup freshness.

## Evidence

- Verified loopback-only binding:
  ```bash
  ss -tlnp | grep 11434
  # LISTEN 0 4096 127.0.0.1:11434 0.0.0.0:* users:(("ollama",pid=<PID>,fd=<FD>))
  ```
- External port probe from outside the VPS (`nc -zv <SERVER_PUBLIC_IP> 11434`): timed out / refused.
- Stress test with 6 concurrent inference requests: cgroup `MemoryHigh=12G` throttled Ollama cleanly; co-located database and Nginx experienced 0 OOM kills and 0 dropped `/health` checks.

## Result

Zero public exposure of the local LLM daemon, predictable RAM isolation for co-located production services, and repeatable pre-release verification via [`preflight-ops-check.sh`](../scripts/preflight-ops-check.sh).

---
*Names, IPs, domains, and tokens are placeholders.*
