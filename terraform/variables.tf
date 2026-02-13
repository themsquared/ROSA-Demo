variable "aws_region" {
  description = "AWS region for resources"
  type        = string
  default     = "us-west-2"
}

variable "cluster_name" {
  description = "EKS cluster name"
  type        = string
  default     = "rosa-demo-eks"
}

variable "cluster_version" {
  description = "Kubernetes version for the EKS control plane"
  type        = string
  default     = "1.29"
}

variable "environment" {
  description = "Environment label"
  type        = string
  default     = "demo"
}

variable "db_name_1" {
  description = "First RDS database name"
  type        = string
  default     = "demodb1"
}

variable "db_name_2" {
  description = "Second RDS database name"
  type        = string
  default     = "demodb2"
}

variable "db_username" {
  description = "RDS master username"
  type        = string
  default     = "admin"
  sensitive   = true
}

variable "db_password" {
  description = "RDS master password"
  type        = string
  sensitive   = true
}

variable "postgres_engine_version" {
  description = "RDS PostgreSQL engine version (e.g. 18.2 for latest)"
  type        = string
  default     = "18.2"
}

variable "db_instance_class" {
  description = "RDS instance class"
  type        = string
  default     = "db.t3.micro"
}

variable "eks_node_instance_types" {
  description = "EKS node group instance types"
  type        = list(string)
  default     = ["t3.small"]
}

variable "eks_node_desired_size" {
  description = "Desired number of EKS nodes"
  type        = number
  default     = 2
}
