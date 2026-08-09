# Self-hosting the summarizer (optional)

PrivateNotetaker works fully without any server: recording, transcription, speaker
detection, titles, and export all run on-device. This guide covers the one optional
feature that needs infrastructure you control: **AI meeting notes** (summary, key
points, action items).

The design constraint, and the reason there is no hosted service: **audio never
leaves your device, and transcript text only ever goes to a server you own.** No
third-party AI API is involved at any point.

## What you're setting up

- A Linux VM (the repo ships Terraform for GCP, but any Linux box works)
- [Ollama](https://ollama.com) running a local LLM (Gemma by default)
- The small FastAPI service in `services/summarizer/` (~100 lines — read it)
- [Tailscale](https://tailscale.com) so the app reaches the server privately,
  with no public ingress

Rough cost on GCP: a CPU-only VM capable of running Gemma responds to a typical
meeting transcript in 30–60 s. Stop the VM when idle — the app's offline queue
waits and retries.

## 1. Provision the VM (GCP path)

Prereqs: a GCP project, `terraform`, `gcloud`, and a Tailscale account with a
[reusable auth key](https://login.tailscale.com/admin/settings/keys).

```bash
cd infra
cat > terraform.tfvars <<EOF
gcp_project_id     = "your-project"
gcp_zone           = "us-west1-b"
tailscale_auth_key = "tskey-auth-…"
EOF
terraform init && terraform apply
```

This creates a VM with **no public IP** (egress via Cloud NAT, admin SSH via IAP),
joins it to your tailnet as `private-notetaker-summarizer`, and installs Ollama +
pulls the model via cloud-init (`infra/cloud-init.yaml`).

Not on GCP? Skip Terraform: any Linux machine on your tailnet with Ollama and
Python works. The service itself has zero cloud dependencies.

## 2. Deploy the summarizer service

Cloud-init deliberately leaves the service code deployment manual so you can
iterate without re-provisioning:

```bash
scp services/summarizer/main.py root@<vm-tailscale-name-or-ip>:/opt/summarizer/main.py
ssh root@<vm> "systemctl restart summarizer && systemctl is-active summarizer"
```

The systemd unit (created by cloud-init) runs uvicorn on `127.0.0.1:8787`.

## 3. Serve it over HTTPS on the tailnet

In the [Tailscale admin console](https://login.tailscale.com/admin/dns): enable
**MagicDNS** and **HTTPS Certificates**. Then on the VM:

```bash
tailscale serve --bg 8787
```

Tailscale terminates TLS with a managed certificate at
`https://private-notetaker-summarizer.<your-tailnet>.ts.net` and proxies to the
localhost-bound service. The hostname resolves only inside your tailnet.

Make sure uvicorn binds to `127.0.0.1` (not `0.0.0.0`) in
`/etc/systemd/system/summarizer.service` so the only way in is through the TLS
front door.

## 4. (Recommended) Lock down the tailnet

Default Tailscale ACLs allow everything between your devices. A minimal policy
allows only your phone/laptop to reach the summarizer on 443 (plus your admin
machine on 22). Example in `docs/NETWORK_AUDIT.md`; adjust IPs to your devices in
the [ACL editor](https://login.tailscale.com/admin/acls).

## 5. Point the app at it

App → Settings → **Summarizer (Optional)** → Base URL:

```
https://private-notetaker-summarizer.<your-tailnet>.ts.net
```

Open a transcribed recording → **Generate Notes**. The first request loads the
model into memory and can take a minute; subsequent requests are faster.

## Troubleshooting

- **"Waiting for connection…"** — Tailscale off on the device, VM stopped, or
  ACLs blocking. The request is queued and retries automatically.
- **Timeouts on long transcripts** — normal on small VMs; the app waits up to
  5 minutes per attempt.
- **No title on generated notes** — you're running an old `main.py`; redeploy
  (step 2).
