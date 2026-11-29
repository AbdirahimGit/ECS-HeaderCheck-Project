terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "headercheck-tfstate-951662620871"
    key          = "headercheck/bootstrap/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }

}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      environment = var.environment
      project     = var.project_name
      component   = "bootstrap-cicd"
      managedby   = "Terraform"
    }
  }
}

