# Max Tune standalone worker

This repository is the deployable background download worker for
[Max Tune](https://github.com/Aliyyan007/max-tune). It is not the web frontend:
it claims queued jobs, resolves provider audio, decrypts/tags/validates artifacts,
publishes them to object storage, and serves short-lived live download handoffs.

The artifact is self-contained. Push this repository as-is — Render, GCP, or
any Docker host can run it without seeing the main project's TypeScript source.

The recommended setup is **fleet bootstrap**: the worker needs only the main
app URL and one shared 32-byte/256-bit fleet secret. At startup it authenticates
to the main deployment's `/api/fleet` endpoint and fills the shared Redis, R2,
job-encryption and provider configuration automatically. Direct environment
variables remain supported as an advanced override, but you no longer copy every
credential into every worker.

## What's in this folder

| File | Purpose |
|---|---|
| `worker.mjs` | entire worker, precompiled — queue logic, all platform downloaders, tagging, bootstrap and Redis coordination |
| `package.json` / `package-lock.json` | minimal runtime dependencies (`ffmpeg-static` and `sharp`) |
| `tools/provision-worker.sh` | Python venv + pinned `bin/amdl` provisioning |
| `tools/spotify-native.py`, `amz-manifest.py`, `amz-license.py` | native helper pipelines invoked by the bundle |
| `Dockerfile` | worker-only container build |
| `render.yaml` | Render blueprint using the minimal bootstrap contract |
| `.env.example` | detailed environment contract and tuning guidance |
| `BUILD-STAMP.json` | artifact provenance |

## Updating the worker

Never edit this folder's implementation manually. In the main project run:

```bash
npm run sync:worker-standalone
```

Then commit/push this folder to its worker repository. Render/GCP redeploys the
single prebuilt artifact atomically.

## Render deployment — minimal setup

1. Push this folder to GitHub.
2. Render → **New → Blueprint** → select the repo. `render.yaml` creates a web
   service with `/ready` health checks and `WORKER_CONCURRENCY=3`.
3. Fill in only these service secrets/settings:
   - `MAXTUNE_MAIN_URL` — main app origin, e.g. `https://max-tune.onrender.com`
   - `FLEET_SHARED_KEY` — exact same 64-hex/32-byte secret as the main app
   - `WORKER_SELF_URL` — the public URL Render assigns this worker, e.g.
     `https://maxtune-worker-1.onrender.com`
4. Deploy. The worker bootstraps missing shared configuration and starts
   claiming jobs. `/health` and `/ready` expose capacity and dependency state.

Add more workers by deploying more services with different names/URLs and the
same fleet secret. Fleet-wide queue caps and account/wrapper leases are enforced
atomically in Redis; workers do not need to know about each other.

## Docker / VPS deployment

```bash
cp .env.example .env
# edit MAXTUNE_MAIN_URL, FLEET_SHARED_KEY, WORKER_SELF_URL
docker build -t maxtune-worker .
docker run -d --restart unless-stopped --env-file .env -p 3101:3101 maxtune-worker
```

The public port is needed for the live-artifact fast lane. Without it jobs can
still complete through object storage, but browser handoff is slower.

## Capacity guidance

- `WORKER_CONCURRENCY=3` is the deliberate Render-free-tier default. Do not
  lower it unless the machine is severely constrained.
- On stronger machines, increase conservatively and measure. A cautious start is
  roughly one job per dedicated vCPU, while preserving memory headroom for
  ffmpeg/native tools.
- Apple throughput is bounded by decryptor capacity, not worker count. A small
  GCP e2-micro decryptor should initially run one heavy decryption at a time;
  extra Apple jobs wait in the queue instead of overloading it.
- Spotify full audio is serialized per connected OAuth/native session. Extra
  workers do not parallelize one Spotify account session.

## Security notes

- `FLEET_SHARED_KEY` is powerful fleet-root material. Use a random 32-byte
  secret (64 hex characters), keep it secret, and rotate it if any worker or
  decryptor is compromised.
- Bootstrap requires HTTPS outside localhost. The API uses constant-time secret
  comparison, rate limiting, no-store responses and an allowlist; it never
  returns `ADMIN_PASSWORD`, VAPID keys or arbitrary environment variables.
- If you intentionally disable bootstrap and configure direct env values, those
  values must remain byte-identical to the main deployment. In particular, a
  mismatched `JOB_PAYLOAD_ENCRYPTION_KEY` makes every job undecryptable.

