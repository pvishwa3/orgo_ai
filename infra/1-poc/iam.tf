data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals { 
        type = "Service" 
        identifiers = ["ec2.amazonaws.com"] 
     }
  }
}

# Instance profile for Windows (SSM)
resource "aws_iam_role" "win_instance" {
  name               = "${var.project}-win-instance-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}
resource "aws_iam_role_policy_attachment" "win_ssm" {
  role       = aws_iam_role.win_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
resource "aws_iam_instance_profile" "win_instance" {
  name = "${var.project}-win-instance-profile"
  role = aws_iam_role.win_instance.name
}

# Image Builder
resource "aws_iam_role" "imgb_instance" {
  name               = "${var.project}-imgb-instance-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}
resource "aws_iam_role_policy_attachment" "imgb_ssm" {
  role       = aws_iam_role.imgb_instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
resource "aws_iam_role_policy_attachment" "imgb_instance_profile" {
  role       = aws_iam_role.imgb_instance.name
  policy_arn = "arn:aws:iam::aws:policy/EC2InstanceProfileForImageBuilder"
}

# S3 permissions for Image Builder logging
resource "aws_iam_role_policy" "imgb_s3_logging" {
  name = "${var.project}-imgb-s3-logging"
  role = aws_iam_role.imgb_instance.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:PutObjectAcl",
          "s3:GetObject"
        ]
        Resource = [
          "arn:aws:s3:::orgo-ai-tfe-state/imagebuilder-logs/*",
          "arn:aws:s3:::orgo-ai-tfe-state/scripts/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:ListBucket"
        ]
        Resource = "arn:aws:s3:::orgo-ai-tfe-state"
        Condition = {
          StringLike = {
            "s3:prefix" = [
              "imagebuilder-logs/*",
              "scripts/*"
            ]
          }
        }
      }
    ]
  })
}

resource "aws_iam_instance_profile" "imgb_instance" {
  name = "${var.project}-imgb-instance-profile"
  role = aws_iam_role.imgb_instance.name
}

data "aws_iam_policy_document" "imgb_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals { 
        type = "Service" 
        identifiers = ["imagebuilder.amazonaws.com"] 
    }
  }
}
resource "aws_iam_role" "imgb_service" {
  name               = "${var.project}-imgb-svc-role"
  assume_role_policy = data.aws_iam_policy_document.imgb_trust.json
}
resource "aws_iam_role_policy_attachment" "imgb_service_policy" {
  role       = aws_iam_role.imgb_service.name
  policy_arn = "arn:aws:iam::aws:policy/EC2InstanceProfileForImageBuilder"
}