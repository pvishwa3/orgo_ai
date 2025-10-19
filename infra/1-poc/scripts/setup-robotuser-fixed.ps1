# RobotUser Setup Script - Fixed Auto-Login Configuration
Write-Host "=== Starting RobotUser Setup ==="

try {
    # Create temp directory
    New-Item -ItemType Directory -Force -Path 'C:\temp'
    
    # Export current security policy
    Write-Host "Exporting current security policy..."
    secedit /export /cfg C:\temp\secpol.cfg /quiet
    
    # Read current policy and modify password complexity
    Write-Host "Temporarily disabling password complexity..."
    $content = Get-Content C:\temp\secpol.cfg
    $newContent = $content -replace "PasswordComplexity = 1", "PasswordComplexity = 0"
    $newContent = $newContent -replace "MinimumPasswordLength = \d+", "MinimumPasswordLength = 1"
    $newContent | Out-File C:\temp\secpol_temp.cfg -Encoding ASCII
    
    # Apply temporary policy
    secedit /configure /db C:\temp\secedit.sdb /cfg C:\temp\secpol_temp.cfg /quiet
    gpupdate /force /wait:0
    
    Write-Host "Waiting for policy to take effect..."
    Start-Sleep -Seconds 10
    
    # Create RobotUser with simple password
    Write-Host "Creating RobotUser with temporary policy..."
    $password = "Robot123"  # Simple password while complexity is disabled
    
    # Remove existing user if present
    $existing = net user RobotUser 2>$null
    if ($LASTEXITCODE -eq 0) {
        net user RobotUser /delete
        Write-Host "Removed existing RobotUser"
    }
    
    # Create new user
    net user RobotUser $password /add /fullname:"Robot User" /comment:"Automation user" /passwordchg:no /expires:never /active:yes
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create RobotUser even with relaxed policy"
    }
    Write-Host "RobotUser created successfully"
    
    # Add to groups
    net localgroup Administrators RobotUser /add
    net localgroup "Remote Desktop Users" RobotUser /add
    Write-Host "Added RobotUser to required groups"
    
    # Restore original security policy
    Write-Host "Restoring original security policy..."
    secedit /configure /db C:\temp\secedit.sdb /cfg C:\temp\secpol.cfg /quiet
    gpupdate /force /wait:0
    
    # Configure auto-login with ALL required registry settings
    Write-Host "Configuring auto-login registry settings..."
    $regPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    
    # Set ALL required registry values explicitly
    Set-ItemProperty -Path $regPath -Name "AutoAdminLogon" -Value "1" -Type String
    Set-ItemProperty -Path $regPath -Name "DefaultUserName" -Value "RobotUser" -Type String
    Set-ItemProperty -Path $regPath -Name "DefaultPassword" -Value $password -Type String
    Set-ItemProperty -Path $regPath -Name "DefaultDomainName" -Value "." -Type String
    Set-ItemProperty -Path $regPath -Name "ForceAutoLogon" -Value "1" -Type String
    Set-ItemProperty -Path $regPath -Name "AutoLogonCount" -Value 999999 -Type DWord
    
    # Remove any conflicting settings that might prevent auto-login
    Remove-ItemProperty -Path $regPath -Name "DisableCAD" -ErrorAction SilentlyContinue
    Remove-ItemProperty -Path $regPath -Name "LogonType" -ErrorAction SilentlyContinue
    
    Write-Host "Auto-login configured successfully"
    
    # Verify all auto-login settings were applied
    Write-Host "Verifying auto-login configuration..."
    $autoLogon = Get-ItemProperty -Path $regPath -Name "AutoAdminLogon" -ErrorAction SilentlyContinue
    $defaultUser = Get-ItemProperty -Path $regPath -Name "DefaultUserName" -ErrorAction SilentlyContinue
    $defaultDomain = Get-ItemProperty -Path $regPath -Name "DefaultDomainName" -ErrorAction SilentlyContinue
    $forceAutoLogon = Get-ItemProperty -Path $regPath -Name "ForceAutoLogon" -ErrorAction SilentlyContinue
    
    if ($autoLogon.AutoAdminLogon -eq "1" -and $defaultUser.DefaultUserName -eq "RobotUser" -and $defaultDomain.DefaultDomainName -eq ".") {
        Write-Host "✓ Auto-login verification passed"
        Write-Host "  AutoAdminLogon: $($autoLogon.AutoAdminLogon)"
        Write-Host "  DefaultUserName: $($defaultUser.DefaultUserName)"
        Write-Host "  DefaultDomainName: $($defaultDomain.DefaultDomainName)"
        Write-Host "  ForceAutoLogon: $($forceAutoLogon.ForceAutoLogon)"
    } else {
        throw "Auto-login verification failed - registry settings not properly applied"
    }
    
    # Clean up temp files
    Remove-Item C:\temp\secpol*.cfg -Force -ErrorAction SilentlyContinue
    Remove-Item C:\temp\secedit.sdb -Force -ErrorAction SilentlyContinue
    
    # Final validation
    $userInfo = net user RobotUser
    if ($LASTEXITCODE -eq 0) {
        Write-Host "=== RobotUser Setup COMPLETED SUCCESSFULLY ==="
        Write-Host "Password: $password"
        Write-Host "Auto-login: ENABLED"
        Write-Host "Registry settings: VERIFIED"
        exit 0
    } else {
        throw "User validation failed"
    }
}
catch {
    Write-Host "=== RobotUser Setup FAILED ==="
    Write-Host "Error: $_"
    
    # Attempt to restore policy on error
    if (Test-Path C:\temp\secpol.cfg) {
        Write-Host "Restoring security policy after error..."
        secedit /configure /db C:\temp\secedit.sdb /cfg C:\temp\secpol.cfg /quiet
        gpupdate /force /wait:0
    }
    
    # Clean up
    Remove-Item C:\temp\secpol*.cfg -Force -ErrorAction SilentlyContinue
    Remove-Item C:\temp\secedit.sdb -Force -ErrorAction SilentlyContinue
    
    exit 1
}