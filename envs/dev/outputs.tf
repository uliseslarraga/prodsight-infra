output "alb_dns_name" {
  value = module.alb.dns_name
}

output "sqs_queue_url" {
  value = module.sqs.queue_url
}

output "rds_endpoint" {
  value = module.rds.db_instance_address
}

output "api_ecr_repository_url" {
  value = aws_ecr_repository.api.repository_url
}

output "worker_ecr_repository_url" {
  value = aws_ecr_repository.worker.repository_url
}
