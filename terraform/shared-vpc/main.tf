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

resource "aws_vpc" "hub" {
  cidr_block           = "10.100.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name    = "superrange-hub"
    Project = "SuperRange"
  }
}

resource "aws_subnet" "hub" {
  vpc_id                  = aws_vpc.hub.id
  cidr_block              = "10.100.1.0/24"
  availability_zone       = var.aws_zone
  map_public_ip_on_launch = true

  tags = {
    Name    = "superrange-hub-subnet"
    Project = "SuperRange"
  }
}

resource "aws_internet_gateway" "hub" {
  vpc_id = aws_vpc.hub.id

  tags = {
    Name    = "superrange-hub-igw"
    Project = "SuperRange"
  }
}

resource "aws_route_table" "hub" {
  vpc_id = aws_vpc.hub.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.hub.id
  }

  tags = {
    Name    = "superrange-hub-rt"
    Project = "SuperRange"
  }
}

resource "aws_route_table_association" "hub" {
  subnet_id      = aws_subnet.hub.id
  route_table_id = aws_route_table.hub.id
}
