# Parent Windows image (Server 2019 instead of 2022 - better SSM compatibility)
data "aws_ssm_parameter" "parent_win_ami" {
  name = "/aws/service/ami-windows-latest/Windows_Server-2019-English-Full-Base"
}

# Split into smaller components due to 16KB AWS limit

# Component 1: Python Installation
resource "aws_imagebuilder_component" "python_install" {
  count                 = local.use_override_ami ? 0 : 1
  name                  = "${var.project}-python-install"
  platform              = "Windows"
  version               = "1.0.16"

  data = <<-COMP
  name: PythonInstall
  description: Install Python 3.11.9 and packages
  schemaVersion: 1.0
  phases:
    - name: build
      steps:
        - name: EnableScriptExecution
          action: ExecutePowerShell
          inputs:
            commands:
              - Set-ExecutionPolicy Bypass -Scope Process -Force

        - name: InstallAWSCLI
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Installing AWS CLI v2...'"
              - "$awsUrl = 'https://awscli.amazonaws.com/AWSCLIV2.msi'"
              - "$awsInstaller = 'C:\\AWSCLIV2.msi'"
              - "Write-Host 'Downloading AWS CLI installer...'"
              - "Invoke-WebRequest -Uri $awsUrl -OutFile $awsInstaller -UseBasicParsing"
              - "Write-Host 'Installing AWS CLI silently...'"
              - "Start-Process msiexec.exe -ArgumentList '/i', $awsInstaller, '/quiet', '/norestart' -Wait"
              - "Write-Host 'AWS CLI installation completed'"
              - "Remove-Item $awsInstaller -Force -ErrorAction SilentlyContinue"
              - "# Add AWS CLI to PATH for current session"
              - "$env:PATH += ';C:\\Program Files\\Amazon\\AWSCLIV2'"
              - "Write-Host 'AWS CLI should now be available'"

        - name: InstallPython
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Starting Python 3.11.9 installation...'"
              - "$pythonUrl = 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe'"
              - "$pythonInstaller = 'C:\\python-installer.exe'"
              - "Write-Host 'Downloading Python installer...'"
              - "Invoke-WebRequest -Uri $pythonUrl -OutFile $pythonInstaller -UseBasicParsing"
              - "Write-Host 'Installing Python silently...'"
              - "Start-Process -FilePath $pythonInstaller -ArgumentList '/quiet', 'InstallAllUsers=1', 'PrependPath=1', 'Include_test=0' -Wait"
              - "Start-Sleep -Seconds 30"
              - "Write-Host 'Verifying Python installation...'"
              - "if (!(Test-Path 'C:\\Program Files\\Python311\\python.exe')) { throw 'Python installation failed - executable not found' }"
              - "Write-Host 'Python installation completed and verified'"
              - "Remove-Item $pythonInstaller -Force"

        - name: InstallPackages
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Installing Python packages...'"
              - "if (!(Test-Path 'C:\\Program Files\\Python311\\python.exe')) { throw 'Python not found - cannot install packages' }"
              - "& 'C:\\Program Files\\Python311\\python.exe' -m pip install --upgrade pip"
              - "if ($LASTEXITCODE -ne 0) { throw 'Pip upgrade failed' }"
              - "& 'C:\\Program Files\\Python311\\python.exe' -m pip install flask waitress pyautogui mss pillow numpy"
              - "if ($LASTEXITCODE -ne 0) { throw 'Package installation failed' }"
              - "Write-Host 'Package installation completed'"
  COMP
}

# Component 2: RobotUser and Agent Setup
resource "aws_imagebuilder_component" "robotuser_agent" {
  count                 = local.use_override_ami ? 0 : 1
  name                  = "${var.project}-robotuser-agent"
  platform              = "Windows"
  version               = "1.0.16"

  data = <<-COMP
  name: DesktopBootstrap
  description: Setup RobotUser auto-login, Python, and agent
  schemaVersion: 1.0
  phases:
    - name: build
      steps:
        - name: EnableScriptExecution
          action: ExecutePowerShell
          inputs: { commands: [ "Set-ExecutionPolicy Bypass -Scope Process -Force" ] }

        - name: DownloadS3Scripts
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Downloading scripts from S3...'"
              - "New-Item -ItemType Directory -Force -Path 'C:\\scripts'"
              - "aws s3 cp s3://orgo-ai-tfe-state/scripts/setup-robotuser-fixed.ps1 C:\\scripts\\setup-robotuser.ps1"
              - "aws s3 cp s3://orgo-ai-tfe-state/scripts/agent.py C:\\scripts\\agent.py"
              - "aws s3 cp s3://orgo-ai-tfe-state/scripts/create-agent.ps1 C:\\scripts\\create-agent.ps1"
              - "aws s3 cp s3://orgo-ai-tfe-state/scripts/validate-build.ps1 C:\\scripts\\validate-build.ps1"
              - "Write-Host 'Scripts downloaded successfully'"

        - name: CreateAgentSetup
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Creating agent using external scripts...'"
              - "New-Item -ItemType Directory -Force -Path 'C:\\agent'"
              - "if (Test-Path 'C:\\scripts\\agent.py') {"
              - "  Copy-Item 'C:\\scripts\\agent.py' 'C:\\agent\\agent.py'"
              - "  Write-Host 'Agent.py copied successfully'"
              - "  if (Test-Path 'C:\\scripts\\create-agent.ps1') {"
              - "    Write-Host 'Running agent validation via create-agent.ps1...'"
              - "    PowerShell -ExecutionPolicy Bypass -File 'C:\\scripts\\create-agent.ps1'"
              - "    if ($LASTEXITCODE -ne 0) { throw 'Agent creation/validation failed' }"
              - "  } else {"
              - "    Write-Host 'create-agent.ps1 not found, skipping agent validation'"
              - "  }"
              - "} else {"
              - "  Write-Host 'External agent files not found, agent setup skipped'"
              - "}"

        - name: CreateRobotUser
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Setting up RobotUser using external script...'"
              - "if (Test-Path 'C:\\scripts\\setup-robotuser.ps1') {"
              - "  PowerShell -ExecutionPolicy Bypass -File 'C:\\scripts\\setup-robotuser.ps1'"
              - "  if ($LASTEXITCODE -ne 0) { throw 'RobotUser setup failed' }"
              - "} else {"
              - "  Write-Host 'External script not found, using inline setup'"
              - "  $password = 'Robot123'"
              - "  net user RobotUser $password /add /fullname:'Robot User' /passwordchg:no /expires:never /active:yes"
              - "  net localgroup Administrators RobotUser /add"
              - "  net localgroup 'Remote Desktop Users' RobotUser /add"
              - "  Write-Host 'Configuring auto-login inline...'"
              - "  $regPath = 'HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon'"
              - "  Set-ItemProperty -Path $regPath -Name 'AutoAdminLogon' -Value '1' -Type String"
              - "  Set-ItemProperty -Path $regPath -Name 'DefaultUserName' -Value 'RobotUser' -Type String"
              - "  Set-ItemProperty -Path $regPath -Name 'DefaultPassword' -Value $password -Type String"
              - "  Set-ItemProperty -Path $regPath -Name 'DefaultDomainName' -Value '.' -Type String"
              - "  Set-ItemProperty -Path $regPath -Name 'ForceAutoLogon' -Value '1' -Type String"
              - "  Set-ItemProperty -Path $regPath -Name 'AutoLogonCount' -Value 999999 -Type DWord"
              - "}"

        - name: EnableAutoLogon
          action: ExecutePowerShell
          inputs:
            commands:
              - "$key = 'HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon'"
              - "Set-ItemProperty $key 'AutoAdminLogon' -Value '1' -Type String"
              - "Set-ItemProperty $key 'DefaultUserName' -Value 'RobotUser' -Type String"
              - "Set-ItemProperty $key 'DefaultPassword' -Value 'Robot123' -Type String"
              - "Set-ItemProperty $key 'DefaultDomainName' -Value '.' -Type String"
              - "Set-ItemProperty $key 'ForceAutoLogon' -Value '1' -Type String"
              - "Set-ItemProperty $key 'AutoLogonCount' -Value '999999' -Type DWord"

        - name: ComprehensiveValidation
          action: ExecutePowerShell
          inputs:
            commands:
              - "Write-Host 'Running comprehensive validation using external script...'"
              - "if (Test-Path 'C:\\scripts\\validate-build.ps1') {"
              - "  PowerShell -ExecutionPolicy Bypass -File 'C:\\scripts\\validate-build.ps1'"
              - "  if ($LASTEXITCODE -ne 0) { throw 'FAIL: Comprehensive validation failed' }"
              - "} else {"
              - "  Write-Host 'External validation script not found, using basic validation'"
              - "  if (!(Test-Path 'C:\\Program Files\\Python311\\python.exe')) { throw 'FAIL: Python not found' }"
              - "  if (!(Test-Path 'C:\\agent\\agent.py')) { throw 'FAIL: Agent not found' }"
              - "  Write-Host '✓ Basic validation passed'"
              - "}"
  COMP
}

resource "aws_imagebuilder_image_recipe" "win_recipe" {
  count        = local.use_override_ami ? 0 : 1
  name         = "${var.project}-recipe"
  version      = "1.0.16"
  parent_image = data.aws_ssm_parameter.parent_win_ami.value

  component {
    component_arn = aws_imagebuilder_component.python_install[0].arn
  }

  component {
    component_arn = aws_imagebuilder_component.robotuser_agent[0].arn
  }

  user_data_base64 = base64encode(<<-USERDATA
    <powershell>
    Write-Host "Starting SSM Agent configuration..."
    Stop-Service -Name "AmazonSSMAgent" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 10
    Start-Service -Name "AmazonSSMAgent"
    Start-Sleep -Seconds 60
    Write-Host "SSM Agent initialization complete"
    </powershell>
    USERDATA
  )

  block_device_mapping {
    device_name = "/dev/sda1"
    ebs {
      volume_size           = 30
      volume_type           = "gp3"
      delete_on_termination = true
      encrypted             = true
    }
  }
}

resource "aws_imagebuilder_infrastructure_configuration" "win_infra" {
  count                         = local.use_override_ami ? 0 : 1
  name                          = "${var.project}-infra"
  instance_types                = ["m6i.xlarge"]
  subnet_id                     = aws_subnet.public.id
  security_group_ids            = [aws_security_group.windows.id]
  instance_profile_name         = aws_iam_instance_profile.imgb_instance.name
  terminate_instance_on_failure = true
  key_pair                      = var.key_name
  
  logging {
    s3_logs {
      s3_bucket_name = "orgo-ai-tfe-state"
      s3_key_prefix  = "imagebuilder-logs/"
    }
  }
}

resource "aws_imagebuilder_distribution_configuration" "win_dist" {
  count = local.use_override_ami ? 0 : 1
  name  = "${var.project}-dist"

  distribution {
    ami_distribution_configuration {
      name               = "${var.project}-ami-{{ imagebuilder:buildDate }}"
      description        = "Windows AMI for ${var.project}"
      target_account_ids = [data.aws_caller_identity.current.account_id]
    }
    region = var.region
  }
}

data "aws_caller_identity" "current" {}

locals {
  use_override_ami = length(var.ami_id_override) > 0
}

resource "aws_imagebuilder_image" "win_image" {
  count                             = local.use_override_ami ? 0 : 1
  image_recipe_arn                  = aws_imagebuilder_image_recipe.win_recipe[0].arn
  infrastructure_configuration_arn = aws_imagebuilder_infrastructure_configuration.win_infra[0].arn
  distribution_configuration_arn   = aws_imagebuilder_distribution_configuration.win_dist[0].arn
  enhanced_image_metadata_enabled  = true
  
  image_tests_configuration {
    image_tests_enabled = true
    timeout_minutes     = 90
  }
  
  tags = { Name = "${var.project}-ami" }
}

locals {
  ami_id = local.use_override_ami ? var.ami_id_override : tolist(aws_imagebuilder_image.win_image[0].output_resources[0].amis)[0].image
}