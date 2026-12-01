output "github_deploy_role_arn" {
  description = "ARN of the deploy role, assumed by GitHub Actions via OIDC"
  value       = aws_iam_role.github_deploy_role.arn
}

output "github_plan_role_arn" {
  description = "ARN of the plan role, assumed by GitHub Actions via OIDC"
  value       = aws_iam_role.github_plan_role.arn
}