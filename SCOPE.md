# terraform-aws-sqs — SCOPE

Composite **app-integration** module for a secure-by-default Amazon SQS queue.
It owns the primary queue and its dead-letter queue (DLQ), the redrive
relationship between them, the redrive-allow scoping on the DLQ, and an
optional queue access policy — so a single module call yields an encrypted,
DLQ-backed queue pair rather than a bare `aws_sqs_queue` that a caller has to
wire up by hand.

- **Module type:** Composite (app_integration — Phase 2 App Integration & Messaging)
- **Primary resource (keystone):** `aws_sqs_queue.this`

## In-scope resources

The module manages **all** of the following (allow-list):

- `aws_sqs_queue.this` — keystone, the primary/source queue
- `aws_sqs_queue.dlq` — optional dead-letter queue, same queue type (standard/FIFO) as `this`, created when `enable_dlq = true` (default). Named via caller-supplied `dlq_name`, or derived from `name` when `dlq_name` is left `null` (`"<name>-dlq"` for standard queues; the `.fifo` suffix is repositioned for FIFO queues, e.g. `"orders.fifo"` → `"orders-dlq.fifo"`) — added during authoring as a documented convenience not spelled out in the original scope, since SCOPE.md did not prescribe a DLQ naming convention
- `aws_sqs_queue_redrive_policy.this` — binds `this` to the DLQ with `maxReceiveCount` (separate resource, not the inline `redrive_policy` argument — see Design decisions)
- `aws_sqs_queue_redrive_allow_policy.dlq` — scopes which source queue ARNs may redrive into the DLQ (separate resource, not the inline `redrive_allow_policy` argument — see Design decisions)
- `aws_sqs_queue_policy.this` — optional caller-supplied JSON access policy on `this` (rendered only when `queue_policy` is non-null)

## Out-of-scope resources (consumed by reference)

Referenced by `arn`/`id`, never created here:

- KMS CMK for SSE-KMS — supplied by `terraform-aws-kms` via `kms_key_arn` (optional, default `null` → SSE-SQS Amazon-managed encryption instead of a CMK)
- Redrive-allow source queue ARNs — caller-supplied `list(string)`, typically the `arn` output of one or more other `terraform-aws-sqs` instances (or any other AWS-account queue that should be permitted to redrive into this module's DLQ)
- Producers/consumers (Lambda event source mappings, ECS tasks, SNS subscriptions, EventBridge targets) — own their own IAM policies and are wired to this module's `arn`/`id` by the caller, not created here
- CloudWatch alarms on DLQ depth/age — belong to `terraform-aws-cloudwatch-log-group` / a future `terraform-aws-cloudwatch-alarm` module, not this one

## Consumes

Optional, by-reference only — this module does not depend on any sibling
module to function (a queue with no KMS key and no policy is a complete,
valid, secure-by-default deployment):

| Input | Type | Source module |
|---|---|---|
| `kms_key_arn` | `string` (optional, default `null`) | `terraform-aws-kms` (CMK `arn`) — omit to use SSE-SQS Amazon-managed encryption |
| `redrive_allow_source_queue_arns` | `list(string)` (optional, default `[]`) | Other `terraform-aws-sqs` instances' `arn` output, or any same-account queue ARN |
| `queue_policy` | `string` (optional JSON, default `null`) | Typically rendered from `aws_iam_policy_document` in the root module, referencing this module's own `arn` (a chicken/egg pattern resolved via a two-pass plan or a data source keyed on the queue name) |

## Required IAM permissions

Least-privilege actions the Terraform identity needs:

| Action | Required for |
|---|---|
| `sqs:CreateQueue`, `sqs:DeleteQueue`, `sqs:GetQueueAttributes`, `sqs:GetQueueUrl`, `sqs:SetQueueAttributes` | Primary queue (`this`) and DLQ lifecycle |
| `sqs:TagQueue`, `sqs:UntagQueue`, `sqs:ListQueueTags` | Tagging both queues |
| `sqs:SetQueueAttributes` | Applying the redrive policy (`RedrivePolicy` attribute) and redrive-allow policy (`RedriveAllowPolicy` attribute) — both provider resources call `SetQueueAttributes` under the hood |
| `sqs:AddPermission`, `sqs:RemovePermission` | `aws_sqs_queue_policy` when a caller-supplied `queue_policy` is set |
| `kms:DescribeKey`, `kms:CreateGrant`, `kms:GenerateDataKey`, `kms:Decrypt` | Only when `kms_key_arn` is supplied — the identity applying Terraform (and later, producers/consumers) needs these against the CMK's key policy |

## AWS Prerequisites

- **No service-linked role** required for SQS.
- **FIFO naming constraint:** when `fifo_queue = true`, `name` MUST end in
  `.fifo` (validated in `variables.tf`); the DLQ, if created, inherits
  `fifo_queue` from `this` and its name must also end `.fifo`.
- **DLQ queue-type parity is an API-enforced requirement, not just a
  convention:** SQS rejects a redrive policy where the source and
  dead-letter queue are not both standard or both FIFO. This module always
  derives the DLQ's `fifo_queue` from `var.fifo_queue`, so parity cannot
  drift.
- **Redrive policy propagation is eventually consistent** — `SetQueueAttributes`
  calls (which both `aws_sqs_queue_redrive_policy` and
  `aws_sqs_queue_redrive_allow_policy` use) can take up to 60 seconds to be
  reflected on all SQS hosts.
- **Message retention ceiling:** `message_retention_seconds` maxes out at
  1,209,600 seconds (14 days) on both the source queue and the DLQ. Per AWS
  guidance, the DLQ's retention should be set **longer** than the source
  queue's so redriven messages are not silently dropped before investigation.
- **Quotas:** default 14-day max retention (above), 120,000 in-flight
  messages per standard queue / 20,000 per FIFO queue (soft, raisable), queue
  name length 1-80 characters.
- **Region:** standard provider-inherited resource — no `region` variable in
  this module (SQS is regional, not a us-east-1 global service).

## Emits

| Output | Description | Consumed by |
|---|---|---|
| `id` | URL of the primary queue (e.g. `https://sqs.<region>.amazonaws.com/<account-id>/<name>`) — **note this is a URL, not the ARN**, and is the value SDKs use for `SendMessage`/`ReceiveMessage` calls | Application/producer/consumer configuration (env vars, Lambda event source mappings) |
| `arn` | ARN of the primary queue (`arn:aws:sqs:<region>:<account-id>:<name>`) — the cross-resource reference type | `terraform-aws-iam-policy` (resource ARNs in IAM statements), `terraform-aws-sns` (subscription/topic policy), Lambda event source mapping, `redrive_allow_source_queue_arns` on sibling DLQ modules |
| `name` | Queue name | Tagging, monitoring, dashboards |
| `url` | Alias of `id` (the provider exposes both attribute names for the same value) | Same consumers as `id`, for callers who prefer the explicit name |
| `dlq_id` | URL of the DLQ (`null` when `enable_dlq = false`) | Consumer tooling that reads the DLQ directly for replay/inspection |
| `dlq_arn` | ARN of the DLQ (`null` when `enable_dlq = false`) | `redrive_allow_source_queue_arns` on other modules, CloudWatch alarms on DLQ depth |
| `dlq_name` | Name of the DLQ (`null` when `enable_dlq = false`) | Tagging, monitoring |
| `tags_all` | All tags incl. provider `default_tags`, computed on `this` | governance/audit |

## Provider gotchas

- **`name` is FORCE-NEW.** Renaming a queue destroys and recreates it —
  in-flight messages are lost. There is no in-place rename in SQS.
- **`fifo_queue` is FORCE-NEW.** A queue cannot be converted between standard
  and FIFO after creation; changing this recreates the queue (and, by
  extension, the DLQ, since this module derives DLQ `fifo_queue` from the
  same variable).
- **Queue URL (`id`) format differs from `arn` format.** `id`/`url` is
  `https://sqs.<region>.amazonaws.com/<account-id>/<name>`; `arn` is
  `arn:aws:sqs:<region>:<account-id>:<name>`. Consumers that need the ARN
  (IAM policies, SNS subscriptions, KMS grants) must use the `arn` output,
  never parse it out of the URL.
- **`visibility_timeout_seconds` vs. consumer processing time.** If a
  consumer (future Lambda/ECS module) takes longer to process a message than
  `visibility_timeout_seconds`, SQS makes the message visible again and a
  second consumer may pick it up — the classic "duplicate processing"
  failure mode. This module surfaces `visibility_timeout_seconds` as a plain
  variable (default AWS value 30s) and documents that callers must size it
  to at least their expected max processing time; it does not attempt to
  infer it from a not-yet-existing consumer module.
- **Preferred-vs-inline redrive arguments.** `aws_sqs_queue` itself accepts
  inline `redrive_policy` and `redrive_allow_policy` JSON-string arguments,
  but the provider docs for `aws_sqs_queue` state the dedicated
  `aws_sqs_queue_redrive_policy` / `aws_sqs_queue_redrive_allow_policy`
  resources are preferred — this module uses the dedicated resources (see
  Design decisions).
- **Queue policy `Version` gotcha.** The `aws_sqs_queue_policy` provider docs
  carry an explicit warning: AWS will hang indefinitely
  ("timeout while waiting" error) creating/updating a queue with an
  associated policy if `Version = "2012-10-17"` is not set in the JSON. Since
  `queue_policy` is caller-supplied JSON, this module cannot enforce this at
  plan time — it is called out in the README Troubleshooting section instead.
- **`tags` vs `tags_all`.** `var.tags` flows to both `this` and `dlq`;
  `tags_all` (surfaced from `this`) is the computed merge of resource tags
  over provider `default_tags` — resource tags win on key conflict.
  `default_tags` is the **caller's** provider-block concern, never set here.
- **HCL conditional object-type unification.** The redrive-allow policy's JSON body has an optional `sourceQueueArns` key (present only for `byQueue`). A direct ternary — `condition ? { redrivePermission = "byQueue", sourceQueueArns = [...] } : { redrivePermission = ... }` — fails `terraform validate` with "Inconsistent conditional result types" because the two branches produce object types with different attribute sets. `main.tf` builds the policy body with `merge({ redrivePermission = var.redrive_allow_policy_type }, var.redrive_allow_policy_type == "byQueue" ? { sourceQueueArns = ... } : {})` instead — `merge()` unifies mismatched object shapes where a ternary cannot. Worth preserving here since the same pattern will recur in any module that conditionally includes an optional JSON key.
- **Destroy ordering.** The redrive policy resources reference the DLQ's
  `arn`; Terraform's implicit dependency graph handles teardown order
  (redrive policy → DLQ), but a DLQ that still has a `RedriveAllowPolicy`
  referencing an external (non-module-managed) source queue ARN will still
  delete cleanly — `RedriveAllowPolicy` is enforced at send-time, not at
  delete-time, so there is no cross-queue destroy-ordering hazard analogous
  to VPC ENIs/NAT gateways.

## Secure-by-default decisions

| Posture | Default | Opt-out |
|---|---|---|
| Encryption at rest | **SSE-SQS** (Amazon-managed `sqs_managed_sse_enabled = true`) when `kms_key_arn` is `null`; **SSE-KMS** via `kms_master_key_id` when a CMK ARN is supplied | Not fully disable-able — SQS server-side encryption cannot be turned off entirely in this module; the only choice is Amazon-managed vs. customer-managed key |
| Dead-letter queue + redrive | **Enabled** (`enable_dlq = true`) with a configurable `max_receive_count` (default `5`) | `enable_dlq = false` — removes the DLQ, redrive policy, and redrive-allow policy entirely |
| Redrive-allow scoping | **`byQueue`** — only the ARNs in `redrive_allow_source_queue_arns` may redrive into the DLQ (defaults to `[this queue's own arn]` when the list is left empty, since a queue is always allowed to redrive into its own configured DLQ) | Set `redrive_allow_policy_type = "allowAll"` to permit any source queue in the account/region to target this DLQ (not recommended — widens blast radius for cross-team queue reuse). `redrive_allow_policy_type = "denyAll"` is also exposed (a third value in AWS's own `redrivePermission` enum, added during authoring alongside the two documented above) — it keeps the DLQ resource in place while temporarily blocking every source queue from redriving into it |
| DLQ message retention | Defaults to the **maximum, 14 days** (`dlq_message_retention_seconds = 1209600`), longer than the source queue's default (4 days), per AWS guidance that a DLQ's retention should exceed the source's | `dlq_message_retention_seconds` override (not recommended below the source queue's retention) |
| Queue access policy | **No policy by default** (`queue_policy = null`) — SQS's implicit default (only the queue owner account can access it via IAM) is already deny-by-default for cross-account access | Supply `queue_policy` to open cross-account or service-principal (SNS/EventBridge/S3) access explicitly |
| Public/cross-account exposure | Not possible by accident — SQS has no "public bucket"-equivalent flag; access is entirely policy-driven and this module ships no policy by default | N/A — document that any `queue_policy` with a wildcard `Principal` is a reviewable risk |

## Design decisions

- **Dedicated redrive-policy resources over inline arguments.** `aws_sqs_queue`
  supports `redrive_policy` and `redrive_allow_policy` as inline JSON-string
  arguments, but the live provider documentation for `aws_sqs_queue`
  explicitly states: *"Terraform will only perform drift detection of its
  value when present in a configuration. It is preferred to use the
  `aws_sqs_queue_redrive_policy` resource instead"* (and the equivalent note
  for `redrive_allow_policy`). This module follows that documented
  preference and uses `aws_sqs_queue_redrive_policy` +
  `aws_sqs_queue_redrive_allow_policy` as separate resources rather than
  inline arguments on `aws_sqs_queue.this` / `aws_sqs_queue.dlq`. Rationale
  beyond the provider's own recommendation:
  - **Decouples lifecycle from the queue resource.** The redrive
    relationship can be created, updated, or removed (`enable_dlq` toggled)
    without touching the `aws_sqs_queue` resource's own diff, reducing
    accidental force-new risk on the queue itself.
  - **Cross-stack / out-of-band friendliness.** Per this module suite's guidance to
    prefer patterns useful for cross-stack management: a separate resource
    lets a future module (or a different Terraform root) attach a redrive
    policy to a queue this module created, or vice versa, without both
    sides needing to own the full `aws_sqs_queue` resource.
  - **Symmetry with `aws_sqs_queue_policy`,** which has no inline-argument
    equivalent conflict warning and is already the standard pattern for
    queue access policies — using dedicated resources for all three
    (`policy`, `redrive_policy`, `redrive_allow_policy`) keeps `main.tf`
    internally consistent rather than mixing inline and dedicated styles.
  - **Tradeoff accepted:** this costs one extra resource address (and one
    extra `SetQueueAttributes` API call) per redrive relationship versus the
    inline form; this is negligible at Terraform apply time and outweighed
    by the maintainability and drift-detection benefits above.
- **DLQ modeled as a second `aws_sqs_queue` inside the same composite**, not a
  separate module, because a DLQ has no independent lifecycle meaning apart
  from the queue it protects — splitting it into its own `terraform-aws-sqs`
  call would force every caller wanting a DLQ to hand-wire two module
  instances plus the redrive resources every time. Keeping it in one
  composite call is the ergonomic default; a caller who genuinely wants a
  DLQ shared across multiple source queues can still set `enable_dlq = false`
  here and point `redrive_allow_source_queue_arns` at a separately-managed
  `terraform-aws-sqs` instance acting as the shared DLQ.
- **`queue_policy` kept as a single opaque JSON string variable** (not a
  deeply-typed `object()`) because IAM/resource policy documents are
  naturally expressed via `aws_iam_policy_document` data sources or
  `jsonencode()` in the caller's root module — modeling every possible
  statement shape inside this module's variable schema would duplicate the
  `aws_iam_policy_document` data source's job for no benefit. This is the
  same pattern used for `policy` inputs elsewhere in the Casey's library (e.g.
  KMS key policies, S3 bucket policies).
- **No `region` variable.** SQS is a regional service with no us-east-1
  global-resource coupling (unlike CloudFront/ACM/WAFv2), so the module
  relies purely on provider inheritance per this module suite's Region convention.
