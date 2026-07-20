###############################################################################
# Identity
###############################################################################

variable "name" {
 description = <<EOT
Name of the primary SQS queue. FORCE-NEW — renaming destroys and recreates the
queue (and its DLQ, redrive policy, and redrive-allow policy); there is no
in-place rename in SQS. Must be 1-80 characters using only ASCII letters,
numbers, underscores, and hyphens. When fifo_queue = true, name MUST end in
the literal ".fifo" suffix (that suffix counts toward the 80-character limit);
when fifo_queue = false, name MUST NOT end in ".fifo".
EOT
 type = string

 validation {
 condition = can(regex("^[A-Za-z0-9_-]+(\\.fifo)?$", var.name))
 error_message = "name may contain only ASCII letters, numbers, underscores, and hyphens, optionally ending in the literal \".fifo\" suffix for FIFO queues."
 }

 validation {
 condition = length(var.name) >= 1 && length(var.name) <= 80
 error_message = "name must be between 1 and 80 characters (including the \".fifo\" suffix, if present)."
 }

 validation {
 condition = var.fifo_queue ? endswith(var.name, ".fifo"): !endswith(var.name, ".fifo")
 error_message = "When fifo_queue = true, name must end in \".fifo\"; when fifo_queue = false, name must not end in \".fifo\"."
 }
}

###############################################################################
# Queue type (FIFO vs standard) — a single module-level switch applied
# identically to the primary queue and the DLQ so queue-type parity can never
# drift (SQS rejects a redrive pair where the source and DLQ are not both
# standard or both FIFO).
###############################################################################

variable "fifo_queue" {
 description = <<EOT
Whether this is a FIFO (First-In-First-Out) queue. FORCE-NEW — a queue cannot
be converted between standard and FIFO after creation; changing this destroys
and recreates both the primary queue and its DLQ (when enable_dlq = true),
since the DLQ always mirrors this value. Defaults to false (standard queue).
When true, name (and dlq_name, if set) must end in ".fifo".
EOT
 type = bool
 default = false
}

variable "content_based_deduplication" {
 description = <<EOT
Enables content-based deduplication for FIFO queues (SQS hashes the message
body to detect duplicates within the 5-minute deduplication interval instead
of requiring a caller-supplied MessageDeduplicationId). Ignored for standard
queues (fifo_queue = false). Defaults to false.
EOT
 type = bool
 default = false
}

variable "deduplication_scope" {
 description = <<EOT
Whether FIFO deduplication occurs at the message-group or queue level.
Ignored for standard queues. One of:
 - "queue": (default) dedup applies across the whole queue.
 - "messageGroup": dedup applies per message group — required (together with
 fifo_throughput_limit = "perMessageGroupId") for the
 high-throughput FIFO mode.
EOT
 type = string
 default = "queue"

 validation {
 condition = contains(["queue", "messageGroup"], var.deduplication_scope)
 error_message = "deduplication_scope must be one of: queue, messageGroup."
 }
}

variable "fifo_throughput_limit" {
 description = <<EOT
Whether the FIFO queue throughput quota applies per queue or per message
group. Ignored for standard queues. One of:
 - "perQueue": (default) the standard FIFO throughput quota.
 - "perMessageGroupId": the high-throughput FIFO mode — requires
 deduplication_scope = "messageGroup".
EOT
 type = string
 default = "perQueue"

 validation {
 condition = contains(["perQueue", "perMessageGroupId"], var.fifo_throughput_limit)
 error_message = "fifo_throughput_limit must be one of: perQueue, perMessageGroupId."
 }
}

###############################################################################
# Queue behavior
###############################################################################

variable "delay_seconds" {
 description = "Seconds to delay delivery of every message added to the queue. 0-900 (15 minutes). Defaults to 0."
 type = number
 default = 0

 validation {
 condition = var.delay_seconds >= 0 && var.delay_seconds <= 900
 error_message = "delay_seconds must be between 0 and 900."
 }
}

variable "max_message_size" {
 description = "Maximum message size in bytes before SQS rejects it. 1024-1048576 (1 KiB-1024 KiB). Defaults to 262144 (256 KiB)."
 type = number
 default = 262144

 validation {
 condition = var.max_message_size >= 1024 && var.max_message_size <= 1048576
 error_message = "max_message_size must be between 1024 and 1048576 bytes."
 }
}

variable "message_retention_seconds" {
 description = <<EOT
Seconds SQS retains a message on the primary queue before discarding it.
60-1209600 (14 days, the AWS ceiling). Defaults to 345600 (4 days, the AWS
default). Should be less than or equal to dlq_message_retention_seconds so a
redriven message is not dropped before it can be investigated.
EOT
 type = number
 default = 345600

 validation {
 condition = var.message_retention_seconds >= 60 && var.message_retention_seconds <= 1209600
 error_message = "message_retention_seconds must be between 60 and 1209600 (14 days)."
 }
}

variable "receive_wait_time_seconds" {
 description = "Seconds a ReceiveMessage call waits for a message to arrive (long polling) before returning. 0-20. Defaults to 0 (short polling); set > 0 to reduce empty-receive cost."
 type = number
 default = 0

 validation {
 condition = var.receive_wait_time_seconds >= 0 && var.receive_wait_time_seconds <= 20
 error_message = "receive_wait_time_seconds must be between 0 and 20."
 }
}

variable "visibility_timeout_seconds" {
 description = <<EOT
Seconds a message stays invisible to other consumers after being received.
0-43200 (12 hours). Defaults to 30 (the AWS default). Must be sized to at
least the consumer's expected maximum processing time — if a consumer takes
longer than this to process and delete a message, SQS makes it visible again
and a second consumer may pick it up (duplicate processing). This module does
not attempt to infer a safe value from a not-yet-existing consumer module.
EOT
 type = number
 default = 30

 validation {
 condition = var.visibility_timeout_seconds >= 0 && var.visibility_timeout_seconds <= 43200
 error_message = "visibility_timeout_seconds must be between 0 and 43200 (12 hours)."
 }
}

###############################################################################
# Encryption (secure by default — SSE-SQS unless a CMK is supplied)
###############################################################################

variable "kms_key_arn" {
 description = <<EOT
KMS key ID, alias, or ARN of a customer-managed CMK used for SSE-KMS
encryption of message content, applied to both the primary queue and the DLQ.
Null (default) uses SSE-SQS — Amazon-owned/managed keys
(sqs_managed_sse_enabled = true) — which is already encryption-at-rest by
default and cannot be turned off entirely by this module. Wire from
terraform-aws-kms (arn output) for a CMK, which enables CloudTrail-auditable,
independently revocable key access for PII-bearing queues.
EOT
 type = string
 default = null
}

variable "kms_data_key_reuse_period_seconds" {
 description = <<EOT
Seconds SQS may reuse a data key to encrypt/decrypt messages before calling
KMS again. 60-86400 (24 hours). Defaults to 300 (5 minutes, the AWS default).
Ignored when kms_key_arn is null (SSE-SQS does not use this setting).
EOT
 type = number
 default = 300

 validation {
 condition = var.kms_data_key_reuse_period_seconds >= 60 && var.kms_data_key_reuse_period_seconds <= 86400
 error_message = "kms_data_key_reuse_period_seconds must be between 60 and 86400 (24 hours)."
 }
}

###############################################################################
# Queue access policy (optional — no policy by default)
###############################################################################

variable "queue_policy" {
 description = <<EOT
Optional JSON resource policy for the primary queue, rendered via a dedicated
aws_sqs_queue_policy (not the inline policy argument on aws_sqs_queue). Null
(default) means no policy is attached — SQS's implicit default (only the
queue-owner account may access it) is already deny-by-default for
cross-account access. Typically produced by an aws_iam_policy_document data
source in the caller's root module.

 !> Must set "Version": "2012-10-17" at the top level of the JSON document, or
 AWS will hang indefinitely ("timeout while waiting") creating/updating the
 queue policy — a documented provider gotcha, not enforceable at plan time
 since this is caller-supplied JSON.
EOT
 type = string
 default = null
}

###############################################################################
# Dead-letter queue + redrive (secure by default — ON)
###############################################################################

variable "enable_dlq" {
 description = <<EOT
Whether to create a dead-letter queue plus its redrive policy and
redrive-allow policy (secure baseline — ON by default). Set false to
remove the DLQ, redrive policy, and redrive-allow policy entirely — a
documented reduction in operability (poison messages loop or are silently
dropped at message_retention_seconds expiry instead of landing somewhere
inspectable).
EOT
 type = bool
 default = true
}

variable "dlq_name" {
 description = <<EOT
Name of the dead-letter queue. FORCE-NEW. Ignored when enable_dlq = false.
Null (default) derives the name from name — "<name>-dlq" for standard queues,
or the ".fifo" suffix repositioned for FIFO queues (e.g. "orders.fifo" ->
"orders-dlq.fifo"). When set explicitly and fifo_queue = true, dlq_name MUST
end in ".fifo" to satisfy the DLQ's queue-type parity with the primary queue.
EOT
 type = string
 default = null

 validation {
 condition = var.dlq_name == null || !var.fifo_queue || endswith(var.dlq_name, ".fifo")
 error_message = "When fifo_queue = true, dlq_name (if set) must end in \".fifo\"."
 }
}

variable "max_receive_count" {
 description = <<EOT
Number of times a consumer may receive a message before SQS moves it to the
DLQ (the redrive policy's maxReceiveCount). 1-1000. Defaults to 5. Ignored
when enable_dlq = false.
EOT
 type = number
 default = 5

 validation {
 condition = var.max_receive_count >= 1 && var.max_receive_count <= 1000
 error_message = "max_receive_count must be between 1 and 1000."
 }
}

variable "dlq_message_retention_seconds" {
 description = <<EOT
Seconds SQS retains a message on the DLQ. 60-1209600 (14 days, the AWS
ceiling). Defaults to the maximum, 1209600 (14 days) — per AWS guidance the
DLQ's retention should exceed the source queue's (message_retention_seconds)
so a redriven message is not silently dropped before it can be investigated.
Ignored when enable_dlq = false.
EOT
 type = number
 default = 1209600

 validation {
 condition = var.dlq_message_retention_seconds >= 60 && var.dlq_message_retention_seconds <= 1209600
 error_message = "dlq_message_retention_seconds must be between 60 and 1209600 (14 days)."
 }

 validation {
 condition = var.dlq_message_retention_seconds >= var.message_retention_seconds
 error_message = "dlq_message_retention_seconds should be >= message_retention_seconds so a redriven message is not dropped from the DLQ before the source queue would have dropped it (AWS guidance)."
 }
}

variable "redrive_allow_policy_type" {
 description = <<EOT
Scope of the DLQ's redrive-allow policy (redrivePermission). One of:
 - "byQueue": (default, secure baseline) only the ARNs in
 redrive_allow_source_queue_arns may redrive into the DLQ.
 - "allowAll": any source queue in the account/Region may target this DLQ —
 widens blast radius for cross-team queue reuse; not
 recommended.
 - "denyAll": no source queue may redrive into the DLQ (effectively
 disables redrive while keeping the DLQ resource itself).
Ignored when enable_dlq = false.
EOT
 type = string
 default = "byQueue"

 validation {
 condition = contains(["byQueue", "allowAll", "denyAll"], var.redrive_allow_policy_type)
 error_message = "redrive_allow_policy_type must be one of: byQueue, allowAll, denyAll."
 }
}

variable "redrive_allow_source_queue_arns" {
 description = <<EOT
ARNs of source queues permitted to redrive into this module's DLQ, used only
when redrive_allow_policy_type = "byQueue" (up to 10 ARNs, an SQS-enforced
limit). Defaults to an empty list, in which case the module falls back to
allowing only this module's own primary queue (arn) to redrive into its own
DLQ — the minimum viable, always-safe default. Typically the arn output of
other terraform-aws-sqs instances that should share this DLQ.
EOT
 type = list(string)
 default = []

 validation {
 condition = length(var.redrive_allow_source_queue_arns) <= 10
 error_message = "redrive_allow_source_queue_arns supports at most 10 ARNs (SQS redrive-allow-policy limit)."
 }
}

###############################################################################
# Universal tail
###############################################################################

variable "tags" {
 description = <<EOT
A map of tags to assign to all taggable resources created by this module (the
primary queue and the DLQ). These merge with provider-level default_tags;
resource tags win on key conflict. The computed tags_all output reflects the
merged set on the primary queue. aws_sqs_queue_policy,
aws_sqs_queue_redrive_policy, and aws_sqs_queue_redrive_allow_policy are not
taggable.
EOT
 type = map(string)
 default = {}
}

variable "timeouts" {
 description = "Optional Terraform operation timeouts, applied to both the primary queue and the DLQ. Defaults (3m create/update/delete) are used for any field left unset."
 type = object({
 create = optional(string)
 update = optional(string)
 delete = optional(string)
 })
 default = {}
}
