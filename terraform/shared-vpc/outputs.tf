output "vpc_id" {
  value = aws_vpc.hub.id
}

output "subnet_id" {
  value = aws_subnet.hub.id
}

output "route_table_id" {
  value = aws_route_table.hub.id
}

output "vpc_cidr" {
  value = aws_vpc.hub.cidr_block
}
