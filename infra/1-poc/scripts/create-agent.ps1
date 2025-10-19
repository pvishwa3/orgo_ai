# Create agent directory and deploy the comprehensive agent
param()

Write-Host "=== Agent Creation Script ==="

try {
    Write-Host "Step 1: Creating agent directory..."
    $agentDir = "C:\agent"
    if (Test-Path $agentDir) {
        Write-Host "Agent directory exists, cleaning up..."
        Remove-Item "$agentDir\*" -Force -Recurse -ErrorAction SilentlyContinue
    } else {
        New-Item -ItemType Directory -Path $agentDir -Force
    }
    Write-Host "✓ Agent directory created successfully"

    Write-Host "Step 2: Validating agent.py..."
    # The agent.py should already be copied to C:\agent\agent.py by the ImageBuilder
    $agentPath = "$agentDir\agent.py"
    
    if (!(Test-Path $agentPath)) {
        throw "Agent.py not found at $agentPath - should have been copied by ImageBuilder"
    }
    
    Write-Host "✓ Agent.py found successfully"

    Write-Host "Step 3: Validating agent file..."
    if (!(Test-Path $agentPath)) {
        throw "Agent file was not created successfully"
    }
    
    $agentContent = Get-Content $agentPath -Raw
    if ($agentContent.Length -lt 100) {
        throw "Agent file appears to be empty or corrupted"
    }
    
    if ($agentContent -notmatch "flask" -or $agentContent -notmatch "health") {
        throw "Agent file does not contain expected content"
    }
    Write-Host "✓ Agent file validation passed"

    Write-Host "Step 4: Testing Python syntax..."
    $pythonPath = "C:\Program Files\Python311\python.exe"
    if (!(Test-Path $pythonPath)) {
        throw "Python not found - ensure Python installation completed first"
    }
    
    & $pythonPath -m py_compile $agentPath
    if ($LASTEXITCODE -ne 0) {
        throw "Agent Python syntax validation failed"
    }
    Write-Host "✓ Python syntax validation passed"

    Write-Host "Step 5: Testing import dependencies..."
    $testScript = @"
import sys
sys.path.insert(0, r'$agentDir')
try:
    import flask
    import pyautogui
    import mss
    import PIL
    from waitress import serve
    print('SUCCESS: All agent dependencies available')
except ImportError as e:
    print(f'ERROR: Missing dependency: {e}')
    exit(1)
"@
    
    $testScript | Out-File -FilePath "C:\test_agent_deps.py" -Encoding UTF8
    & $pythonPath "C:\test_agent_deps.py"
    if ($LASTEXITCODE -ne 0) {
        throw "Agent dependency validation failed"
    }
    Remove-Item "C:\test_agent_deps.py" -Force
    Write-Host "✓ Agent dependency validation passed"

    Write-Host "=== Agent Creation COMPLETED SUCCESSFULLY ==="
    exit 0

} catch {
    Write-Error "AGENT CREATION FAILED: $_"
    Write-Host "=== Agent Creation FAILED ==="
    exit 1
}