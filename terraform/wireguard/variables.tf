variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "vpc_id" {
  description = "Hub VPC ID (from shared-vpc module)"
  type        = string
}

variable "subnet_id" {
  description = "Hub subnet ID (from shared-vpc module)"
  type        = string
}

variable "aws_key_name" {
  description = "AWS key pair name for SSH access"
  type        = string
}

variable "num_ranges" {
  description = "Number of student ranges; generates this many client configs"
  type        = number
  default     = 30
}

variable "admin_cidrs" {
  description = "CIDRs allowed to SSH to the WireGuard server for admin/config retrieval"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}
