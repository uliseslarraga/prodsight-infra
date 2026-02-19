variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "project_name" {
  type    = string
  default = "prodsight"
}

variable "env" {
  type    = string
  default = "dev"
}

variable "vpc_cidr" {
  type    = string
  default = "10.30.0.0/16"
}

variable "api_container_port" {
  type    = number
  default = 8080
}

variable "api_cpu" {
  type    = number
  default = 512
}

variable "api_memory" {
  type    = number
  default = 1024
}

variable "worker_cpu" {
  type    = number
  default = 256
}

variable "worker_memory" {
  type    = number
  default = 512
}

variable "api_image_tag" {
  type        = string
  description = "ECR tag to deploy for API (e.g., sha-xxxx or v1.0.0)"
  default     = "main"
}

variable "worker_image_tag" {
  type        = string
  description = "ECR tag to deploy for Worker (e.g., sha-xxxx or v1.0.0)"
  default     = "main"
}

variable "db_username" {
  type    = string
  default = "prodsight"
}

variable "db_name" {
  type    = string
  default = "prodsight"
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}
