###############################################################################
# Primary outputs — id + arn
###############################################################################

output "id" {
 description = <<EOT
URL of the primary queue (e.g. "https://sqs.<region>.amazonaws.com/<account-id>/<name>").
Note this is a URL, not the ARN — it is the value SDKs use for
SendMessage/ReceiveMessage calls and Lambda event source mappings.
EOT
 value = aws_sqs_queue.this.id
}

output "arn" {
 description = "ARN of the primary queue (arn:aws:sqs:<region>:<account-id>:<name>) — the cross-resource reference type for IAM policies, SNS subscriptions, and KMS grants."
 value = aws_sqs_queue.this.arn
}

###############################################################################
# Additional primary-queue outputs
###############################################################################

output "name" {
 description = "Name of the primary queue."
 value = aws_sqs_queue.this.name
}

output "url" {
 description = "Alias of id — the queue URL (the provider exposes both attribute names for the same value)."
 value = aws_sqs_queue.this.url
}

output "tags_all" {
 description = "All tags on the primary queue, including those inherited from provider default_tags."
 value = aws_sqs_queue.this.tags_all
}

###############################################################################
# Dead-letter queue outputs — null when enable_dlq = false
###############################################################################

output "dlq_id" {
 description = "URL of the dead-letter queue. Null when enable_dlq = false."
 value = try(aws_sqs_queue.dlq["this"].id, null)
}

output "dlq_arn" {
 description = "ARN of the dead-letter queue. Null when enable_dlq = false. Wire into redrive_allow_source_queue_arns on sibling modules, or CloudWatch alarms on DLQ depth."
 value = try(aws_sqs_queue.dlq["this"].arn, null)
}

output "dlq_name" {
 description = "Name of the dead-letter queue. Null when enable_dlq = false."
 value = try(aws_sqs_queue.dlq["this"].name, null)
}
