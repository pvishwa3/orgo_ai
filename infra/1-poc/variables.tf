variable "region" { 
    type = string
    default = "us-east-1" 
}
variable "project"  { 
    type = string
    default = "win-cua-poc" 
}

# Networking
variable "vpc_cidr" { 
    type = string
    default = "10.30.0.0/16" 
}
variable "private_cidrs" { 
    type = list(string)
    default = ["10.30.1.0/24","10.30.2.0/24"] 
}

# Pool
variable "warm_pool_size" { 
    type = number 
    default = 3 
}
variable "instance_type" { 
    type = string 
    default = "m6i.large" 
} # supports hibernation
variable "key_name"  { 
    type = string 
    default = null 
}        # optional for emergency RDP

# Windows image build
variable "windows_admin_password" {
  type      = string
  sensitive = true
  default   = "P@ssw0rd1234!"
}
# optional override: skip builder + use an existing AMI id
variable "ami_id_override"   { 
    type = string 
    default = "" 
}