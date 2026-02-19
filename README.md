# ProdSight AWS Dev Deployment (Terraform)

This Terraform scaffold deploys a **3-tier (public / app / data)** architecture on **AWS us-east-1** across **3 AZs**.

It includes:
- VPC with 3 AZs using `terraform-aws-modules/vpc/aws`
- Public ALB + private ECS Fargate services (API + Worker)
- Private DB subnets + RDS PostgreSQL using `terraform-aws-modules/rds/aws`
- SQS queue using `terraform-aws-modules/sqs/aws`
- ECR repos for API + Worker (for mirroring GHCR → ECR)
- IAM roles for ECS task execution and task roles for SQS access
- CloudWatch log groups

## Prereqs
- Terraform >= 1.6
- AWS credentials configured (dev account)
- AWS CLI installed

## 1) Deploy infrastructure (creates ECR repos)
```bash
cd infra/envs/dev
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply
```

## 2) Mirror GHCR images to ECR
After `terraform apply`, copy the output ECR repo URLs into your GitHub secrets (or adjust your CI to read them).

A starter workflow is included: `gh-actions-mirror-ghcr-to-ecr.yml`

## Outputs
- `alb_dns_name` → use as API base URL
- `api_ecr_repository_url`, `worker_ecr_repository_url`
- `sqs_queue_url`
- `rds_endpoint`

## Notes
- NAT Gateway is set to **single NAT** for dev cost control. For production, set `single_nat_gateway = false`.
- DB is **not publicly accessible**; only ECS tasks can reach it.
- Outbox/SQS: API task role has `sqs:SendMessage`, Worker has consume/delete permissions.

