data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  name = "${var.project_name}-${var.env}"

  azs = slice(data.aws_availability_zones.available.names, 0, 3)

  public_subnets   = [for i in range(3) : cidrsubnet(var.vpc_cidr, 8, i)]
  private_subnets  = [for i in range(3) : cidrsubnet(var.vpc_cidr, 8, i + 10)]
  database_subnets = [for i in range(3) : cidrsubnet(var.vpc_cidr, 8, i + 20)]

  api_log_group    = "/ecs/${local.name}-api"
  worker_log_group = "/ecs/${local.name}-worker"

  api_image    = "${aws_ecr_repository.api.repository_url}:${var.api_image_tag}"
  worker_image = "${aws_ecr_repository.worker.repository_url}:${var.worker_image_tag}"
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "5.5.1"

  name = local.name
  cidr = var.vpc_cidr

  azs              = local.azs
  public_subnets   = local.public_subnets
  private_subnets  = local.private_subnets
  database_subnets = local.database_subnets

  enable_nat_gateway   = true
  single_nat_gateway   = true
  enable_dns_hostnames = true
  enable_dns_support   = true

  create_database_subnet_group = true
  create_database_subnet_route_table = true

  tags = {
    Project = var.project_name
    Env     = var.env
  }
}

resource "aws_ecr_repository" "api" {
  name                 = "${local.name}-api"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
}

resource "aws_ecr_repository" "worker" {
  name                 = "${local.name}-worker"
  image_tag_mutability = "MUTABLE"
  force_delete         = true
}

module "sqs" {
  source  = "terraform-aws-modules/sqs/aws"
  version = "4.0.2"

  name = "${local.name}-events-queue"

  tags = {
    Project = var.project_name
    Env     = var.env
  }
}

resource "aws_security_group" "alb" {
  name        = "${local.name}-alb-sg"
  description = "ALB SG"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "HTTP from internet (dev)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name}-alb-sg" }
}

resource "aws_security_group" "api_tasks" {
  name        = "${local.name}-api-tasks-sg"
  description = "API tasks SG"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "From ALB"
    from_port       = var.api_container_port
    to_port         = var.api_container_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name}-api-tasks-sg" }
}

resource "aws_security_group" "worker_tasks" {
  name        = "${local.name}-worker-tasks-sg"
  description = "Worker tasks SG"
  vpc_id      = module.vpc.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name}-worker-tasks-sg" }
}

resource "aws_security_group" "rds" {
  name        = "${local.name}-rds-sg"
  description = "RDS SG"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description     = "Postgres from ECS tasks"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.api_tasks.id, aws_security_group.worker_tasks.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${local.name}-rds-sg" }
}

module "rds" {
  source  = "terraform-aws-modules/rds/aws"
  version = "6.6.0"

  identifier = "${local.name}-postgres"

  engine               = "postgres"
  engine_version       = "16.12"
  family               = "postgres16"
  major_engine_version = "16"
  instance_class       = var.db_instance_class

  allocated_storage = var.db_allocated_storage
  manage_master_user_password = true
  db_name           = var.db_name
  username          = var.db_username
  port              = 5432

  create_db_subnet_group = false
  db_subnet_group_name   = module.vpc.database_subnet_group

  vpc_security_group_ids = [aws_security_group.rds.id]

  publicly_accessible   = false
  multi_az              = false
  storage_encrypted     = true
  skip_final_snapshot   = true
  deletion_protection   = false

  tags = {
    Project = var.project_name
    Env     = var.env
  }
}

module "alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "9.13.0"

  name               = "${local.name}-alb"
  load_balancer_type = "application"
  vpc_id             = module.vpc.vpc_id
  subnets            = module.vpc.public_subnets
  security_groups    = [aws_security_group.alb.id]

  target_groups = {
    api = {
      create_attachment = false
      name_prefix      = "api-"
      backend_protocol = "HTTP"
      backend_port     = var.api_container_port
      target_type      = "ip"
      health_check = {
        enabled             = true
        path                = "/actuator/health"
        healthy_threshold   = 2
        unhealthy_threshold = 3
        timeout             = 5
        interval            = 15
        matcher             = "200"
      }
    }
  }

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      forward = {
        target_group_key = "api"
      }
    }
  }

  tags = {
    Project = var.project_name
    Env     = var.env
  }
}

resource "aws_ecs_cluster" "this" {
  name = "${local.name}-cluster"
}

resource "aws_cloudwatch_log_group" "api" {
  name              = local.api_log_group
  retention_in_days = 14
}

resource "aws_cloudwatch_log_group" "worker" {
  name              = local.worker_log_group
  retention_in_days = 14
}

data "aws_iam_policy_document" "ecs_task_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ecs_task_execution" {
  name               = "${local.name}-ecs-task-exec"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution_attach" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role" "api_task" {
  name               = "${local.name}-api-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
}

resource "aws_iam_role" "worker_task" {
  name               = "${local.name}-worker-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_task_assume.json
}

data "aws_iam_policy_document" "api_sqs" {
  statement {
    actions   = [
        "sqs:SendMessage",
        "sqs:GetQueueAttributes",
        "sqs:GetQueueUrl"
    ]
    resources = [module.sqs.queue_arn]
  }
}

resource "aws_iam_policy" "api_sqs" {
  name   = "${local.name}-api-sqs"
  policy = data.aws_iam_policy_document.api_sqs.json
}

resource "aws_iam_role_policy_attachment" "api_sqs_attach" {
  role       = aws_iam_role.api_task.name
  policy_arn = aws_iam_policy.api_sqs.arn
}

data "aws_iam_policy_document" "worker_sqs" {
  statement {
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility",
      "sqs:GetQueueUrl"
    ]
    resources = [module.sqs.queue_arn]
  }
}

resource "aws_iam_policy" "worker_sqs" {
  name   = "${local.name}-worker-sqs"
  policy = data.aws_iam_policy_document.worker_sqs.json
}

resource "aws_iam_role_policy_attachment" "worker_sqs_attach" {
  role       = aws_iam_role.worker_task.name
  policy_arn = aws_iam_policy.worker_sqs.arn
}

data "aws_iam_policy_document" "ecs_read_db_secret" {
  statement {
    sid     = "ReadRdsMasterSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.rds.db_instance_master_user_secret_arn]
  }
}

resource "aws_iam_policy" "ecs_read_db_secret" {
  name   = "${local.name}-ecs-read-db-secret"
  policy = data.aws_iam_policy_document.ecs_read_db_secret.json
}

resource "aws_iam_role_policy_attachment" "ecs_read_db_secret_attach" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = aws_iam_policy.ecs_read_db_secret.arn
}

resource "aws_ecs_task_definition" "api" {
  family                   = "${local.name}-api"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.api_cpu
  memory                   = var.api_memory
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.api_task.arn

  container_definitions = jsonencode([
    {
      name      = "api"
      image     = local.api_image
      essential = true
      portMappings = [{ containerPort = var.api_container_port, protocol = "tcp" }]
      environment = [
        { name = "SPRING_DATASOURCE_URL", value = "jdbc:postgresql://${module.rds.db_instance_address}:5432/${var.db_name}" },
        { name = "SPRING_DATASOURCE_USERNAME", value = var.db_username },
        { name = "APP_AWS_REGION", value = var.aws_region },
        { name = "APP_SQS_QUEUE_URL", value = module.sqs.queue_url },
        { name = "APP_SQS_QUEUE_NAME", value = module.sqs.queue_name },
        { name = "SPRING_PROFILES_ACTIVE", value = var.env }
      ]
      secrets = [
        {
          name      = "SPRING_DATASOURCE_PASSWORD"
          valueFrom = "${module.rds.db_instance_master_user_secret_arn}:password::"
        }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.api.name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "ecs"
        }
      }
    }
  ])
}

resource "aws_ecs_task_definition" "worker" {
  family                   = "${local.name}-worker"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.worker_cpu
  memory                   = var.worker_memory
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.worker_task.arn

  container_definitions = jsonencode([
    {
      name      = "worker"
      image     = local.worker_image
      essential = true

      environment = [
        { name = "AWS_REGION", value = var.aws_region },
        # DB pieces (non-secret)
        { name = "DB_HOST", value = module.rds.db_instance_address },
        { name = "DB_PORT", value = "5432" },
        { name = "DB_NAME", value = var.db_name },
        { name = "DB_USER", value = var.db_username },
        # SQS
        { name = "APP_SQS_QUEUE_URL", value = module.sqs.queue_url },
        { name = "SQS_QUEUE_NAME", value = "${local.name}-events-queue" }
      ]
      secrets = [
        {
          name      = "DB_PASSWORD"
          valueFrom = "${module.rds.db_instance_master_user_secret_arn}:password::"
        }
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.worker.name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "ecs"
        }
      }
    }
  ])
}

resource "aws_ecs_service" "api" {
  name            = "${local.name}-api"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.api.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.private_subnets
    security_groups  = [aws_security_group.api_tasks.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = module.alb.target_groups["api"].arn
    container_name   = "api"
    container_port   = var.api_container_port
  }

  depends_on = [module.alb]
}

resource "aws_ecs_service" "worker" {
  name            = "${local.name}-worker"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.worker.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.private_subnets
    security_groups  = [aws_security_group.worker_tasks.id]
    assign_public_ip = false
  }
}
