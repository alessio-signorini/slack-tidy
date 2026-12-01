# Deployment

slack-tidy is a batch job. It has no server and no inbound network. Run it on demand (weekly or monthly) from a dev container, or schedule the container image.

**State lives in Slack** (warnings, keep acknowledgements). The local cache is only a speed-up, so losing it is safe: the next run rescans and finds the existing warnings in Slack.

## Image

The root [Dockerfile](../Dockerfile) is a multi-stage build on `ruby:3.4-slim`:

- Gems are installed without the dev and test groups.
- It runs as a non-root user (UID 10001), with `WORKDIR /app`, `ENV SLACK_TIDY_DATA_DIR=/data`, `VOLUME /data`, `ENTRYPOINT ["slack-tidy"]` and `CMD ["doctor"]`.
- The root filesystem can be read-only: it writes only to `/data` (cache, audit log, reports, exports) and `/tmp`.
- It honors the proxy and CA variables at runtime. `--build-arg CA_BUNDLE="$(cat corp-ca.crt)"` bakes in a corporate CA.
- `HEALTHCHECK NONE`, because it is a batch job.

```sh
docker build -t slack-tidy .
docker build --build-arg CA_BUNDLE="$(cat corp-ca.crt)" -t slack-tidy .   # behind a TLS-intercepting proxy
```

## `docker run`

```sh
# Env file with SLACK_* tokens, a /data volume, read-only root
docker run --rm --env-file .env -v slack-tidy-data:/data --read-only --tmpfs /tmp slack-tidy doctor

# Plan without writing anything
docker run --rm --env-file .env -v slack-tidy-data:/data --read-only --tmpfs /tmp slack-tidy archive plan --dry-run

# Through a proxy with a mounted CA bundle
docker run --rm --env-file .env \
  -e HTTPS_PROXY=http://proxy.internal:3128 -e NO_PROXY=localhost \
  -e SLACK_TIDY_CA_BUNDLE=/certs/ca.pem -v "$PWD/corp-ca.pem:/certs/ca.pem:ro" \
  -v slack-tidy-data:/data --read-only --tmpfs /tmp slack-tidy archive warn --yes

# Credentials injected by the proxy: no tokens in the container at all
docker run --rm -e SLACK_CREDENTIALS_VIA_PROXY=true -e HTTPS_PROXY=http://credential-proxy:8080 \
  -v slack-tidy-data:/data --read-only --tmpfs /tmp slack-tidy doctor
```

The `/data` volume must be writable by UID 10001.

## Recommended cadence

| Command | When |
|---|---|
| `archive warn` | Weekly or monthly |
| `archive apply` | After the grace period (default 7 days, so 8 days after `warn`) |
| `merge plan` | Monthly, reviewed by a human |
| `cleanup plan` | Monthly. `cleanup apply` stays a manual, reviewed step. |

Use `--yes` for scheduled runs, `--post-summary CHANNEL` to tell people what happened, and `--limit` to cap each run. Check exit codes: `2` means degraded (a permission or the LLM is missing), `3` a configuration error.

## Kubernetes CronJob

Monthly `archive warn`, then `archive apply` eight days later, sharing a PVC for `/data`. With credentials from a Secret:

```yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: slack-tidy-data }
spec:
  accessModes: [ReadWriteOnce]
  resources: { requests: { storage: 1Gi } }
---
apiVersion: batch/v1
kind: CronJob
metadata: { name: slack-tidy-warn }
spec:
  schedule: "0 6 1 * *"
  concurrencyPolicy: Forbid
  jobTemplate:
    spec:
      backoffLimit: 0
      template:
        spec:
          restartPolicy: Never
          securityContext: { runAsUser: 10001, runAsGroup: 10001, fsGroup: 10001 }
          containers:
            - name: slack-tidy
              image: registry.example.com/slack-tidy:latest
              args: ["archive", "warn", "--yes", "--post-summary", "ops-notifications"]
              envFrom:
                - secretRef: { name: slack-tidy-tokens }   # SLACK_BOT_TOKEN, SLACK_ADMIN_TOKEN, ...
              securityContext: { readOnlyRootFilesystem: true, allowPrivilegeEscalation: false }
              volumeMounts:
                - { name: data, mountPath: /data }
                - { name: tmp, mountPath: /tmp }
          volumes:
            - name: data
              persistentVolumeClaim: { claimName: slack-tidy-data }
            - name: tmp
              emptyDir: {}
---
apiVersion: batch/v1
kind: CronJob
metadata: { name: slack-tidy-apply }
spec:
  schedule: "0 6 9 * *"        # eight days after the warning run
  concurrencyPolicy: Forbid
  jobTemplate:
    spec:
      backoffLimit: 0
      template:
        spec:
          restartPolicy: Never
          securityContext: { runAsUser: 10001, runAsGroup: 10001, fsGroup: 10001 }
          containers:
            - name: slack-tidy
              image: registry.example.com/slack-tidy:latest
              args: ["archive", "apply", "--yes", "--post-summary", "ops-notifications"]
              envFrom:
                - secretRef: { name: slack-tidy-tokens }
              securityContext: { readOnlyRootFilesystem: true, allowPrivilegeEscalation: false }
              volumeMounts:
                - { name: data, mountPath: /data }
                - { name: tmp, mountPath: /tmp }
          volumes:
            - name: data
              persistentVolumeClaim: { claimName: slack-tidy-data }
            - name: tmp
              emptyDir: {}
```

When a proxy injects the credentials, drop the `envFrom` secret and set instead:

```yaml
env:
  - { name: SLACK_CREDENTIALS_VIA_PROXY, value: "true" }
  - { name: HTTPS_PROXY, value: "http://credential-proxy.internal:8080" }
```

Because the PVC is `ReadWriteOnce` and both jobs mount it, keep them on the same node or use a storage class that allows it. Or skip the PVC: the cache is disposable and `archive apply` auto-scans when stale (`--max-age`), re-finding warnings in Slack.

## ECS scheduled task outline

1. Task definition: the image, `readonlyRootFilesystem: true`, `user: "10001"`, a `/data` volume (EFS access point owned by 10001, or an ephemeral volume since state lives in Slack) and a `/tmp` volume.
2. Secrets: `secrets` entries from Secrets Manager or SSM for `SLACK_BOT_TOKEN`, `SLACK_ADMIN_TOKEN` (and `SLACK_DISCOVERY_TOKEN`); for Bedrock use the task role with `bedrock:InvokeModel` and set `BEDROCK_REGION` and the model IDs.
3. Two EventBridge schedules: `cron(0 6 1 * ? *)` with command `["archive","warn","--yes"]` and `cron(0 6 9 * ? *)` with `["archive","apply","--yes"]`.
4. Alarm on a non-zero task exit code (`1`, `3`) and optionally `2`.
