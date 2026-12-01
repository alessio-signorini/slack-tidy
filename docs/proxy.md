# Proxy and credentials

All outbound HTTP (Slack, Anthropic, Bedrock) goes through one HTTP layer, so one set of proxy settings covers everything. The proxy is optional everywhere.

## Proxy environment variables

| Variable | Meaning |
|---|---|
| `HTTPS_PROXY`, `HTTP_PROXY`, `NO_PROXY` (and lowercase forms) | The standard variables. `NO_PROXY` takes hosts, domain suffixes (`.corp.example`), `host:port`, CIDRs (`10.0.0.0/8`) and `*`. |
| `SLACK_PROXY`, `ANTHROPIC_PROXY`, `BEDROCK_PROXY` | Per-service override. The value `none` disables the proxy for that service. |

`slack-tidy doctor` prints the effective proxy per service, with passwords masked, and makes one request per service through it (Slack `auth.test`, and a tiny LLM request when an LLM is configured).

## CA bundles (TLS-intercepting proxies)

Set `SSL_CERT_FILE` or `SLACK_TIDY_CA_BUNDLE` to a PEM file. `SLACK_TIDY_CA_BUNDLE` wins when both are set. In the dev container, drop `*.crt` files into `.devcontainer/certs/` before building the image. For the production image, pass the PEM text with `--build-arg CA_BUNDLE="$(cat corp-ca.crt)"`, or mount a bundle and set `SLACK_TIDY_CA_BUNDLE`.

## Timeouts, retries and logging

Connect 10 s, read 60 s (LLM 180 s); configurable under `http.*`. `Retry-After` is honored on HTTP 429. 5xx responses and network errors are retried with exponential backoff and jitter, up to `http.max_attempts`. The `User-Agent` is `slack-tidy/<version>`.

At debug level (`--verbose`) the HTTP layer logs method, host, path, status and latency. It **never** logs `Authorization`, `x-api-key`, AWS signature headers, tokens in query strings, or bodies. `SLACK_TIDY_DEBUG_BODIES=true` logs bodies anyway, and `doctor` warns when it is set.

## Credentials injected by a proxy

If a proxy adds the credentials, slack-tidy sends none and tells the proxy which credential to add.

### Slack

Set `SLACK_CREDENTIALS_VIA_PROXY=true`. Then:

- No `Authorization` header is sent.
- Every request carries `X-Slack-Tidy-Token-Role: bot|admin|discovery`. The proxy must inject the matching token for that role.
- A role counts as available only if it appears in `SLACK_TOKEN_ROLES` (comma-separated, default `bot,admin,discovery`). `doctor` confirms each one with a probe.

Example request as the proxy sees it:

```
POST /api/chat.postMessage HTTP/1.1
Host: slack.com
X-Slack-Tidy-Token-Role: bot
User-Agent: slack-tidy/0.1.0
Content-Type: application/json; charset=utf-8
```

### Anthropic

`ANTHROPIC_CREDENTIALS_VIA_PROXY=true` omits the `x-api-key` header. Point `ANTHROPIC_BASE_URL` at the proxy if it is not on the transparent path. Requests keep the `anthropic-version: 2023-06-01` header.

### Bedrock

`BEDROCK_AUTH=proxy` sends the request **unsigned**, and the proxy signs it. Set `BEDROCK_ENDPOINT` to the proxy URL if needed. The default `BEDROCK_AUTH=sigv4` signs with the standard AWS credential chain.

## Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| `Cannot reach Slack (ConnectionFailed)` | Proxy or network. Check `HTTPS_PROXY`, `NO_PROXY` and the `doctor` proxy line. |
| `SSLError` / certificate verify failed | A TLS-intercepting proxy. Set `SLACK_TIDY_CA_BUNDLE` or `SSL_CERT_FILE`. |
| `returned a non-JSON response` | A proxy is returning its own page (login, block). Check credentials and allow-lists. |
| `invalid_auth` for a role with credentials via proxy | The proxy is not injecting a token for that role. Check `X-Slack-Tidy-Token-Role` handling and `SLACK_TOKEN_ROLES`. |
| Works for Slack but not the LLM | `ANTHROPIC_PROXY`/`BEDROCK_PROXY` override the global proxy per service. `doctor` shows what each service uses. |
