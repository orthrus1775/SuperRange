terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

resource "aws_security_group" "ansible" {
  name        = "superrange-ansible-controller"
  description = "Ansible controller in hub VPC"
  vpc_id      = var.vpc_id

  # SSH from admin CIDRs for operator access
  ingress {
    description = "SSH admin"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = var.admin_cidrs
  }

  # All outbound — needs to reach range instances via VPC peering
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "superrange-ansible-sg"
    Project = "SuperRange"
  }
}

resource "aws_instance" "ansible" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [aws_security_group.ansible.id]
  key_name               = var.aws_key_name

  user_data = file("${path.module}/user_data.sh")

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
  }

  tags = {
    Name    = "superrange-ansible-controller"
    Project = "SuperRange"
  }
}

# Public IP so operator can SSH in to kick off provisioning runs
resource "aws_eip" "ansible" {
  instance = aws_instance.ansible.id
  domain   = "vpc"

  tags = {
    Name    = "superrange-ansible-eip"
    Project = "SuperRange"
  }
}
