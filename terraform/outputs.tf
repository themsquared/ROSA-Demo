output "eks_cluster_name" {
  description = "EKS cluster name"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "EKS API endpoint"
  value       = module.eks.cluster_endpoint
  sensitive   = true
}

output "eks_configure_kubectl" {
  description = "Configure kubectl command"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}

output "rds1_endpoint" {
  description = "RDS instance 1 endpoint (hostname)"
  value       = aws_db_instance.rds1.address
}

output "rds2_endpoint" {
  description = "RDS instance 2 endpoint (hostname)"
  value       = aws_db_instance.rds2.address
}

output "rds_port" {
  description = "RDS port"
  value       = aws_db_instance.rds1.port
}

output "rds1_database_name" {
  description = "RDS instance 1 database name"
  value       = aws_db_instance.rds1.db_name
}

output "rds2_database_name" {
  description = "RDS instance 2 database name"
  value       = aws_db_instance.rds2.db_name
}

output "rds_connection_info" {
  description = "Connection details for deployments (use Terraform output -json)"
  value = {
    rds1 = {
      host     = aws_db_instance.rds1.address
      port     = aws_db_instance.rds1.port
      database = aws_db_instance.rds1.db_name
      user     = var.db_username
    }
    rds2 = {
      host     = aws_db_instance.rds2.address
      port     = aws_db_instance.rds2.port
      database = aws_db_instance.rds2.db_name
      user     = var.db_username
    }
  }
  sensitive = true
}
