output "ami_id" {
  value       = local.ami_id
  description = "Windows AMI used for warm pool"
}

output "warm_instance_ids" {
  value       = [for i in aws_instance.warm : i.id]
  description = "Warm pool instance IDs (hibernate-enabled)"
}

output "private_subnet_ids" {
  value = [for s in aws_subnet.private : s.id]
}