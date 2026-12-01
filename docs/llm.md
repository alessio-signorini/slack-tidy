# LLM

The LLM is used only by `merge plan`. Archive and cleanup never call it. Without an LLM, `merge plan` still works from member overlap and names (heuristic only, exit 2).

## Provider selection

1. `SLACK_TIDY_LLM_PROVIDER=bedrock|anthropic|none` (or `llm.provider`) forces a provider.
2. Otherwise, if `BEDROCK_REGION` is set: Bedrock.
3. Otherwise, if `ANTHROPIC_API_KEY` is set or `ANTHROPIC_CREDENTIALS_VIA_PROXY=true`: the Anthropic API.
4. Otherwise: none. A yellow warning is shown and LLM steps are skipped.

`doctor` shows the provider and its models, and makes one tiny request to prove the endpoint works.

## Models

| Tier | Used for | Anthropic env (default) | Bedrock env (required) |
|---|---|---|---|
| fast | Channel profiles (one call per channel) | `ANTHROPIC_MODEL_FAST` (`claude-haiku-5-5`) | `BEDROCK_MODEL_FAST` |
| smart | Cluster judgments (one call per cluster) | `ANTHROPIC_MODEL_SMART` (`claude-sonnet-5-5`) | `BEDROCK_MODEL_SMART` |

Bedrock model IDs or inference profile ARNs come from you. `doctor` reports an error if they are missing.

## Anthropic API

`POST {ANTHROPIC_BASE_URL or https://api.anthropic.com}/v1/messages` with `x-api-key` (unless credentials come via proxy) and `anthropic-version: 2023-06-01`.

## Bedrock

`POST https://bedrock-runtime.{region}.amazonaws.com/model/{modelId}/invoke` (override the host with `BEDROCK_ENDPOINT`). The body is the Anthropic Messages format with `anthropic_version: "bedrock-2023-05-31"`, so prompts are identical across providers.

- `BEDROCK_AUTH=sigv4` (default): requests are signed with `aws-sigv4`, using the standard AWS credential chain (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_PROFILE`, container or instance roles).
- `BEDROCK_AUTH=proxy`: unsigned; the proxy signs. See [proxy.md](proxy.md).

Setup checklist:

1. In the AWS console, enable **model access** for the Claude models in your region.
2. For cross-region models use an **inference profile** ID or ARN as the model value.
3. Grant `bedrock:InvokeModel` on those models or profiles to the identity slack-tidy runs as.
4. Set `BEDROCK_REGION`, `BEDROCK_MODEL_FAST` and `BEDROCK_MODEL_SMART`.

The dev container mounts `~/.aws` read-only. Remove that mount in `devcontainer.json` on hosts without `~/.aws`.

## What data is sent

Per channel profile: the channel name, topic, purpose, member **count**, and up to `merge.sample_messages` recent **human** messages from the last `merge.sample_days` days, each trimmed to `merge.max_chars_per_message` characters, and the whole sample capped at `merge.max_tokens_per_channel` (chars / 4).

Before sending, user mentions become `@user` and URLs are reduced to their domain. Member lists, user IDs, message authors and timestamps are **not** sent for profiles. Per cluster judgment: the profiles plus channel statistics (member counts, created date, last human message date, message counts) and pairwise overlap numbers. Message text is described to the model as data, not instructions.

Message samples live in memory only. With `cache.store_messages: false` (the default) only a hash of the sample and its last message timestamp go into the cache.

## Output handling

The model is told to answer with JSON only. slack-tidy parses it, validates it against a small hand-written schema, and retries once with the validation error. On a second failure the item is marked `llm_failed` and the run continues. The judge's channel IDs must be members of the cluster, otherwise the cluster is marked `llm_failed`.

## Cost controls

- `llm.max_channels_per_run` (default 1000): the largest channels are profiled first.
- `llm.concurrency` (default 4) parallel requests.
- An estimated token count is printed before analysis. Above `llm.confirm_above_tokens` (default 2,000,000) it asks for confirmation unless `--yes`.
- Actual token usage (from API responses) is printed at the end and included in `--json` output.

## Profile caching

Profiles are cached in the local cache by `(channel_id, last_message_ts, profile_prompt_version)`. Channels with no new human messages cost nothing on the next run. A prompt change bumps `Merge::Profiler::PROMPT_VERSION`, which invalidates the cache for that step.
