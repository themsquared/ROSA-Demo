terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# VPC and subnets for EKS and RDS
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.0"

  name = "${var.cluster_name}-vpc"
  cidr = "10.0.0.0/16"

  azs             = ["${var.aws_region}a", "${var.aws_region}b"]
  private_subnets = ["10.0.1.0/24", "10.0.2.0/24"]
  public_subnets  = ["10.0.101.0/24", "10.0.102.0/24"]

  enable_nat_gateway   = true
  single_nat_gateway   = true
  enable_dns_hostnames = true
  enable_dns_support   = true

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
  }
}

# EKS cluster
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = var.cluster_name
  cluster_version = var.cluster_version

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  # Allow kubectl from outside the VPC (e.g. laptop). Private access remains for in-VPC.
  cluster_endpoint_public_access  = true
  cluster_endpoint_private_access = true
  # Optional: restrict public API to specific CIDRs (e.g. ["1.2.3.4/32"]). Default 0.0.0.0/0.
  # cluster_endpoint_public_access_cidrs = ["0.0.0.0/0"]

  enable_cluster_creator_admin_permissions = true

  eks_managed_node_groups = {
    default = {
      name            = "default"
      instance_types  = var.eks_node_instance_types
      min_size        = 1
      max_size        = 4
      desired_size    = var.eks_node_desired_size
    }
  }
}

# Security group for RDS (allow access from EKS nodes and cluster)
resource "aws_security_group" "rds" {
  name_prefix = "${var.cluster_name}-rds-"
  description = "RDS access from EKS"
  vpc_id      = module.vpc.vpc_id

  # Pods (including egress waypoint) egress via the node SG; cluster SG used for control-plane/data-plane
  ingress {
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [module.eks.node_security_group_id, module.eks.cluster_primary_security_group_id]
    description     = "PostgreSQL from EKS nodes and cluster"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

# RDS PostgreSQL instances (2)
resource "aws_db_subnet_group" "main" {
  name       = "${var.cluster_name}-db-subnet"
  subnet_ids = module.vpc.private_subnets
}

locals {
  postgres_major = split(".", var.postgres_engine_version)[0]
  pg_family     = "postgres${local.postgres_major}"
}

resource "aws_db_parameter_group" "main" {
  name   = "${var.cluster_name}-pg-${local.postgres_major}"
  family = local.pg_family
  # No custom parameters; works across PG 15–18 (log_connections format changed in PG18)
}

resource "aws_db_instance" "rds1" {
  identifier     = "${var.cluster_name}-rds-1"
  engine         = "postgres"
  engine_version = var.postgres_engine_version

  instance_class    = var.db_instance_class
  allocated_storage = 20
  storage_type      = "gp3"

  db_name  = var.db_name_1
  username = var.db_username
  password = var.db_password
  port     = 5432

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  parameter_group_name   = aws_db_parameter_group.main.name
  publicly_accessible    = false

  skip_final_snapshot     = true
  deletion_protection    = false
  backup_retention_period = 7
  multi_az               = false
  apply_immediately      = true
}

resource "aws_db_instance" "rds2" {
  identifier     = "${var.cluster_name}-rds-2"
  engine         = "postgres"
  engine_version = var.postgres_engine_version

  instance_class    = var.db_instance_class
  allocated_storage = 20
  storage_type      = "gp3"

  db_name  = var.db_name_2
  username = var.db_username
  password = var.db_password
  port     = 5432

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  parameter_group_name   = aws_db_parameter_group.main.name
  publicly_accessible    = false

  skip_final_snapshot     = true
  deletion_protection    = false
  backup_retention_period = 7
  multi_az               = false
  apply_immediately      = true
}
