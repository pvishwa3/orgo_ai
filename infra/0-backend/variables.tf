variable "region" {
  type        = string
  default     = "us-east-1"
  description = "AWS region"
}

variable "state_bucket" {
  type        = string
  description = "Globally-unique S3 bucket name for Terraform state"
}

variable "lock_table" {
  type        = string
  default     = "tf-state-locks"
  description = "DynamoDB table for state locking"
}