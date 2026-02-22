terraform {
  backend "s3" {
    bucket = "terraform-state-culr-22-02-2026"
    key    = "dev/prodsight/terraform.tfstate"
    region = "us-east-1"
  }
}
