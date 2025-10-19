terraform {
  required_version = ">= 1.6.0"

  backend "s3" {
    bucket         = "orgo-ai-tfe-state"   # <-- fill from 0-backend output
    key            = "windows-warm-pool/terraform.tfstate"
    region         = "us-east-1"
    dynamodb_table = "tf-state-locks"            # <-- keep in sync with 0-backend
    encrypt        = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.50.0"
    }
  }
}