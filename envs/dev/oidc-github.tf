############################################
# GitHub OIDC Provider (one per AWS account)
############################################
# If you already have this in your AWS account, you can skip it.
resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  client_id_list = ["sts.amazonaws.com"]

  # GitHub's OIDC thumbprint. This value is commonly used; keep as-is unless your org requires a different trust chain.
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

############################################
# Inputs
############################################
variable "github_org" {
  type        = string
  description = "GitHub org/user that owns the repo"
}

variable "github_repo_api" {
  type        = string
  description = "GitHub API repo name (without org/ prefix)"
}

variable "github_repo_worker" {
  type        = string
  description = "GitHub Worker repo name (without org/ prefix)"
}

variable "role_name" {
  type        = string
  description = "IAM role name"
}

############################################
# Least-privilege ECR push policy
############################################
data "aws_iam_policy_document" "ecr_push" {
  # Needed for docker login to ECR
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # Push/pull layers & images for one repo
  statement {
    sid = "EcrPushPullOneRepo"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:ListImages",
      "ecr:PutImage",
      "ecr:UploadLayerPart"
    ]
    resources = [
        aws_ecr_repository.api.arn, 
        aws_ecr_repository.worker.arn]
  }
}

resource "aws_iam_policy" "ecr_push" {
  name   = "${var.role_name}-ecr-push"
  policy = data.aws_iam_policy_document.ecr_push.json
}

############################################
# Role assumable by GitHub Actions via OIDC
############################################
module "github_actions_mirror_role" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-assumable-role-with-oidc"
  version = "5.39.1"

  create_role = true
  role_name   = var.role_name

  provider_url = replace(aws_iam_openid_connect_provider.github.url, "https://", "")

  # Lock this role to a specific repo + branch/tag refs.
  # GitHub "sub" formats include:
  # - repo:ORG/REPO:ref:refs/heads/main
  # - repo:ORG/REPO:ref:refs/tags/v1.2.3
  oidc_fully_qualified_subjects = [
    "repo:${var.github_org}/${var.github_repo_api}:ref:refs/heads/main",
    "repo:${var.github_org}/${var.github_repo_worker}:ref:refs/heads/main",
    "repo:${var.github_org}/${var.github_repo_api}:ref:refs/tags/v*",
    "repo:${var.github_org}/${var.github_repo_worker}:ref:refs/tags/v*"
  ]

  # Optional extra hardening recommended by GitHub docs:
  # Ensure the token audience matches sts.amazonaws.com
  oidc_fully_qualified_audiences = ["sts.amazonaws.com"]

  role_policy_arns = [aws_iam_policy.ecr_push.arn]
}

output "github_actions_role_arn" {
  value = module.github_actions_mirror_role.iam_role_arn
}
