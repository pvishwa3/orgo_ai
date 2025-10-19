# Launch template with hibernation
resource "aws_launch_template" "warm_lt" {
  name_prefix   = "${var.project}-lt-"
  image_id      = local.ami_id
  instance_type = var.instance_type
  key_name      = var.key_name

  iam_instance_profile { name = aws_iam_instance_profile.win_instance.name }

  network_interfaces {
    subnet_id                   = values(aws_subnet.private)[0].id
    security_groups             = [aws_security_group.windows.id]
    associate_public_ip_address = false
  }

  hibernation_options { configured = true }

  # Note: User data removed for Fast Launch compatibility
  # Fast Launch doesn't allow user data in launch templates

  tag_specifications {
    resource_type = "instance"
    tags = { Project = var.project, Role = "windows-warm" }
  }

  lifecycle { create_before_destroy = true }
}

# Enable Fast Launch for this AMI
# Note: Fast Launch feature may not be directly supported in Terraform AWS provider yet
# Consider using aws_launch_template configurations or AWS CLI for Fast Launch setup
# resource "aws_ec2_image_fast_launch" "fast_launch" {
#   image_id               = local.ami_id
#   max_parallel_launches  = 5
#   snapshot_configuration { target_resource_count = 5 }
#   launch_template        { launch_template_id = aws_launch_template.warm_lt.id }
# }

# Individually managed warm instances (your pool manager will start/stop --hibernate)

resource "null_resource" "fast_launch_setup" {
  provisioner "local-exec" {
    command = <<-EOT
      # Check if Fast Launch is already enabled
      FAST_LAUNCH_STATE=$(aws ec2 describe-fast-launch-images --image-ids ${local.ami_id} --query 'FastLaunchImages[0].State' --output text 2>/dev/null || echo "not-found")
      
      if [ "$FAST_LAUNCH_STATE" = "enabled" ] || [ "$FAST_LAUNCH_STATE" = "enabling" ]; then
        echo "Fast Launch already enabled for AMI ${local.ami_id} (state: $FAST_LAUNCH_STATE)"
        exit 0
      else
        echo "Enabling Fast Launch for AMI ${local.ami_id}"
        aws ec2 enable-fast-launch \
          --image-id ${local.ami_id} \
          --max-parallel-launches 6 \
          --snapshot-configuration TargetResourceCount=5 \
          --launch-template LaunchTemplateId=${aws_launch_template.warm_lt.id},Version=\$Latest
        
        if [ $? -eq 0 ]; then
          echo "Fast Launch enabled successfully"
        else
          echo "Fast Launch failed to enable"
          exit 1
        fi
      fi
    EOT
  }

  triggers = {
    ami_id             = local.ami_id
    launch_template_id = aws_launch_template.warm_lt.id
  }
}

resource "aws_instance" "warm" {
  count                       = var.warm_pool_size
  ami                         = local.ami_id
  instance_type               = var.instance_type
  subnet_id                   = values(aws_subnet.private)[(count.index) % length(aws_subnet.private)].id
  vpc_security_group_ids      = [aws_security_group.windows.id]
  iam_instance_profile        = aws_iam_instance_profile.win_instance.name
  key_name                    = var.key_name
  hibernation                 = true
  
  # Fast boot user data - just start the pre-installed agent
  user_data_base64 = base64encode(<<-POW
    <powershell>
    # Ensure Administrator password as fallback
    net user Administrator "${var.windows_admin_password}"
    
    # Fast boot agent startup (Python already installed in AMI)
    Write-Host "Starting fast boot agent setup..."
    
    # Verify Python and agent are already installed
    $pythonExe = "C:\Program Files\Python311\python.exe"
    $agentPath = "C:\agent\agent.py"
    
    if (Test-Path $pythonExe -and Test-Path $agentPath) {
      Write-Host "Python and agent found - configuring scheduled task..."
      
      # Remove existing task if it exists
      Unregister-ScheduledTask -TaskName "RobotAgent" -Confirm:$false -ErrorAction SilentlyContinue
      
      # Create scheduled task for RobotUser
      $action = New-ScheduledTaskAction -Execute $pythonExe -Argument $agentPath -WorkingDirectory "C:\agent"
      $trigger = New-ScheduledTaskTrigger -AtLogOn
      $principal = New-ScheduledTaskPrincipal -UserId "RobotUser" -LogonType Interactive -RunLevel Highest
      Register-ScheduledTask -TaskName "RobotAgent" -Action $action -Trigger $trigger -Principal $principal -Force
      
      # Set minimal delay for fast startup
      $task = Get-ScheduledTask -TaskName "RobotAgent"
      $task.Triggers[0].Delay = "PT3S"
      $task | Set-ScheduledTask
      
      Write-Host "Fast boot setup completed - agent will start in 3 seconds after RobotUser login"
    } else {
      Write-Host "ERROR: Python or agent not found in AMI - check ImageBuilder setup"
      Write-Host "Python path: $pythonExe (exists: $(Test-Path $pythonExe))"
      Write-Host "Agent path: $agentPath (exists: $(Test-Path $agentPath))"
    }
    </powershell>
  POW
  )

  tags = {
    Name    = "${var.project}-warm-${count.index}"
    Project = var.project
    Role    = "windows-warm"
  }

  # depends_on = [aws_ec2_fast_launch.fast_launch] # Commented out until Fast Launch is properly supported
}