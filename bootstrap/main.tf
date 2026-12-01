resource "aws_iam_openid_connect_provider" "github_oidc_provider" {
  url = "https://token.actions.githubusercontent.com"

  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "github_deploy_role" {
  name = "${var.project_name}-${var.environment}-github-deploy-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github_oidc_provider.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:AbdirahimGit@249873902/ECS-HeaderCheck-Project@1454690417:ref:refs/heads/main"
          }
        }
      },
    ]
  })
}

resource "aws_iam_policy" "github_deploy_policy" {
  name = "${var.project_name}-${var.environment}-github-deploy-policy"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AppServices"
        Effect   = "Allow"
        Action   = ["ec2:*", "ecs:*", "elasticloadbalancing:*", "ecr:*", "logs:*", "route53:*", "acm:ListCertificates", "acm:DescribeCertificate"]
        Resource = "*"
      },
      {
        Sid      = "TerraformState"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
        Resource = ["arn:aws:s3:::headercheck-tfstate-951662620871", "arn:aws:s3:::headercheck-tfstate-951662620871/*"]
      },
      {
        Sid    = "IamLimited"
        Effect = "Allow"
        Action = ["iam:GetRole", "iam:CreateRole", "iam:DeleteRole", "iam:TagRole",
        "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:PassRole", "iam:ListAttachedRolePolicies", "iam:ListRolePolicies", "iam:ListInstanceProfilesForRole"]
        Resource = "arn:aws:iam::951662620871:role/${var.project_name}-${var.environment}-ecs-*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "github_deploy_attach" {
  role       = aws_iam_role.github_deploy_role.name
  policy_arn = aws_iam_policy.github_deploy_policy.arn
}


resource "aws_iam_role" "github_plan_role" {
  name = "${var.project_name}-${var.environment}-github-plan-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = aws_iam_openid_connect_provider.github_oidc_provider.arn
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = [
              "repo:AbdirahimGit@249873902/ECS-HeaderCheck-Project@1454690417:pull_request",
              "repo:AbdirahimGit@249873902/ECS-HeaderCheck-Project@1454690417:ref:refs/heads/main"
            ]
          }
        }
      },
    ]
  })
}

resource "aws_iam_policy" "github_plan_policy" {
  name = "${var.project_name}-${var.environment}-github-plan-policy"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "TerraformState"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = ["arn:aws:s3:::headercheck-tfstate-951662620871", "arn:aws:s3:::headercheck-tfstate-951662620871/*"]
      },
      {
        Sid      = "StateLock"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:DeleteObject"]
        Resource = "arn:aws:s3:::headercheck-tfstate-951662620871/headercheck/terraform.tfstate.tflock"
      },
      {
        Sid    = "ReadAppServices"
        Effect = "Allow"
        Action = [
          "ec2:Describe*",
          "elasticloadbalancing:Describe*",
          "ecs:Describe*", "ecs:List*",
          "ecr:Describe*", "ecr:Get*", "ecr:List*",
          "logs:Describe*", "logs:List*",
          "route53:Get*", "route53:List*",
          "acm:ListCertificates", "acm:DescribeCertificate",
          "iam:Get*", "iam:List*"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "github_plan_attach" {
  role       = aws_iam_role.github_plan_role.name
  policy_arn = aws_iam_policy.github_plan_policy.arn
}