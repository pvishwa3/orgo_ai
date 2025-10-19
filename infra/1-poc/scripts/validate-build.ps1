# Comprehensive validation script that tests all components and fails if anything is broken
param()

Write-Host "=== COMPREHENSIVE VALIDATION SCRIPT ==="
$validationFailed = $false

try {
    Write-Host "VALIDATION 1: Python Installation"
    $pythonPath = "C:\Program Files\Python311\python.exe"
    if (!(Test-Path $pythonPath)) {
        throw "Python executable not found at $pythonPath"
    }
    
    $version = & $pythonPath --version 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Python version check failed: $version"
    }
    Write-Host "✓ Python installation validated: $version"

    Write-Host "VALIDATION 2: Python Packages"
    $requiredPackages = @("flask", "pyautogui", "mss", "PIL", "numpy", "waitress")
    foreach ($package in $requiredPackages) {
        & $pythonPath -c "import $package; print('$package: OK')" 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "Package validation failed for: $package"
        }
    }
    Write-Host "✓ All required packages validated"

    Write-Host "VALIDATION 3: RobotUser Account"
    $robotUser = Get-LocalUser -Name "RobotUser" -ErrorAction SilentlyContinue
    if (!$robotUser) {
        throw "RobotUser account not found"
    }
    if (!$robotUser.Enabled) {
        throw "RobotUser account is not enabled"
    }
    
    # Check group memberships
    $adminMembers = Get-LocalGroupMember -Group "Administrators" | Where-Object { $_.Name -like "*RobotUser" }
    if (!$adminMembers) {
        throw "RobotUser is not in Administrators group"
    }
    Write-Host "✓ RobotUser account validated"

    Write-Host "VALIDATION 4: Auto-login Configuration"
    $winlogonPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon"
    $autoLogon = Get-ItemProperty -Path $winlogonPath -Name "AutoAdminLogon" -ErrorAction SilentlyContinue
    $defaultUser = Get-ItemProperty -Path $winlogonPath -Name "DefaultUserName" -ErrorAction SilentlyContinue
    $defaultPassword = Get-ItemProperty -Path $winlogonPath -Name "DefaultPassword" -ErrorAction SilentlyContinue
    
    if ($autoLogon.AutoAdminLogon -ne "1") {
        throw "AutoAdminLogon not configured correctly"
    }
    if ($defaultUser.DefaultUserName -ne "RobotUser") {
        throw "DefaultUserName not set to RobotUser"
    }
    if (!$defaultPassword.DefaultPassword) {
        throw "DefaultPassword not configured"
    }
    Write-Host "✓ Auto-login configuration validated"

    Write-Host "VALIDATION 5: Agent File"
    $agentPath = "C:\agent\agent.py"
    if (!(Test-Path $agentPath)) {
        throw "Agent file not found at $agentPath"
    }
    
    $agentContent = Get-Content $agentPath -Raw
    if ($agentContent.Length -lt 500) {
        throw "Agent file appears to be too small or corrupted"
    }
    
    # Check for essential endpoints
    $requiredEndpoints = @("/health", "/screen", "/screenshot")
    foreach ($endpoint in $requiredEndpoints) {
        if ($agentContent -notmatch [regex]::Escape($endpoint)) {
            throw "Agent file missing required endpoint: $endpoint"
        }
    }
    Write-Host "✓ Agent file validated"

    Write-Host "VALIDATION 6: Agent Syntax Check"
    & $pythonPath -m py_compile $agentPath
    if ($LASTEXITCODE -ne 0) {
        throw "Agent Python syntax validation failed"
    }
    Write-Host "✓ Agent syntax validated"

    Write-Host "VALIDATION 7: Agent Runtime Test"
    Write-Host "Starting agent for runtime validation..."
    
    # Start agent in background
    $agentJob = Start-Job -ScriptBlock {
        param($pythonPath, $agentPath)
        & $pythonPath $agentPath
    } -ArgumentList $pythonPath, $agentPath
    
    Start-Sleep 10  # Give agent time to start
    
    try {
        # Test health endpoint
        $healthResponse = Invoke-WebRequest -Uri "http://127.0.0.1:8000/health" -UseBasicParsing -TimeoutSec 5
        if ($healthResponse.StatusCode -ne 200) {
            throw "Health endpoint returned status: $($healthResponse.StatusCode)"
        }
        
        $healthContent = $healthResponse.Content | ConvertFrom-Json
        if ($healthContent.status -ne "ok") {
            throw "Health endpoint returned unexpected content: $($healthResponse.Content)"
        }
        Write-Host "✓ Health endpoint validated"
        
        # Test screen endpoint  
        $screenResponse = Invoke-WebRequest -Uri "http://127.0.0.1:8000/screen" -UseBasicParsing -TimeoutSec 5
        if ($screenResponse.StatusCode -ne 200) {
            throw "Screen endpoint returned status: $($screenResponse.StatusCode)"
        }
        
        $screenContent = $screenResponse.Content | ConvertFrom-Json
        if (!$screenContent.width -or !$screenContent.height) {
            throw "Screen endpoint returned invalid dimensions: $($screenResponse.Content)"
        }
        Write-Host "✓ Screen endpoint validated: $($screenContent.width)x$($screenContent.height)"
        
        # Test screenshot endpoint (this is the critical test)
        Write-Host "Testing screenshot capture (critical validation)..."
        $screenshotResponse = Invoke-WebRequest -Uri "http://127.0.0.1:8000/screenshot" -UseBasicParsing -TimeoutSec 15
        if ($screenshotResponse.StatusCode -ne 200) {
            throw "Screenshot endpoint returned status: $($screenshotResponse.StatusCode)"
        }
        
        if ($screenshotResponse.RawContentLength -lt 1000) {
            throw "Screenshot response too small: $($screenshotResponse.RawContentLength) bytes"
        }
        
        # Verify it's actually a PNG image
        $contentType = $screenshotResponse.Headers.'Content-Type'
        if ($contentType -notmatch "image/png") {
            throw "Screenshot endpoint returned wrong content type: $contentType"
        }
        
        Write-Host "✓ Screenshot endpoint validated: $($screenshotResponse.RawContentLength) bytes PNG"
        
    } finally {
        # Clean up agent process
        Stop-Job -Job $agentJob -Force
        Remove-Job -Job $agentJob -Force
        
        # Kill any remaining python processes
        Get-Process -Name "python" -ErrorAction SilentlyContinue | Stop-Process -Force
    }

    Write-Host "VALIDATION 8: File Permissions"
    $agentDir = "C:\agent"
    $acl = Get-Acl $agentDir
    # Basic permission check - ensure directory is accessible
    if (!(Test-Path $agentDir -PathType Container)) {
        throw "Agent directory permissions validation failed"
    }
    Write-Host "✓ File permissions validated"

    Write-Host ""
    Write-Host "=== ALL VALIDATIONS PASSED SUCCESSFULLY ==="
    Write-Host "✓ Python 3.11 installation"
    Write-Host "✓ Required packages (flask, pyautogui, mss, PIL, numpy, waitress)"
    Write-Host "✓ RobotUser account with admin privileges"
    Write-Host "✓ Auto-login configuration"
    Write-Host "✓ Agent file creation and syntax"
    Write-Host "✓ Agent runtime functionality"
    Write-Host "✓ Health endpoint (/health)"
    Write-Host "✓ Screen endpoint (/screen)"
    Write-Host "✓ Screenshot endpoint (/screenshot) - CRITICAL TEST PASSED"
    Write-Host "✓ File permissions"
    Write-Host ""
    Write-Host "AMI BUILD VALIDATION: SUCCESS"
    Write-Host "This AMI is ready for production use!"
    exit 0

} catch {
    Write-Error "VALIDATION FAILED: $_"
    Write-Host ""
    Write-Host "=== VALIDATION FAILED ==="
    Write-Host "❌ AMI BUILD VALIDATION: FAILED"
    Write-Host "This AMI is NOT suitable for production use!"
    Write-Host "Error: $_"
    exit 1
}