param(
    [string]$DbUser = "gardening_user",
    [string]$DbPass = "strongpassword",
    [string]$DbName = "gardening_app",
    [string]$BackendPort = "8000",
    [string]$FrontendPort = "5173",
    [string]$AllowOrigin = "http://localhost:5173"
)

function Require-Command($name) {
    if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
        Write-Error "Missing required command: $name. Please install it and re-run."
        exit 1
    }
}

function Test-PortFree($port) {
    $inUse = Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Where-Object { $_.LocalPort -eq [int]$port }
    return -not $inUse
}

function Confirm-Step($message) {
    Write-Host "$message [y/N]" -ForegroundColor Yellow
    $resp = Read-Host
    if ($resp -ne "y" -and $resp -ne "Y") {
        Write-Host "Aborted."
        exit 1
    }
}

Write-Host "🌱 Hardened setup starting..."

# 0) Safety pre-checks
Require-Command python
Require-Command git
Require-Command npm
Require-Command alembic

# Optional: Check for psql to create DB if needed
$psqlAvailable = $true
try { Require-Command psql } catch { $psqlAvailable = $false }

# 1) Ports check
if (-not (Test-PortFree $BackendPort)) { Write-Error "Port $BackendPort is in use. Choose a different BACKEND_PORT."; exit 1 }
if (-not (Test-PortFree $FrontendPort)) { Write-Error "Port $FrontendPort is in use. Choose a different FRONTEND_PORT."; exit 1 }

# 2) Confirm dependency installation
Confirm-Step "Proceed to install pinned backend and frontend dependencies?"

# 3) Backend setup
Write-Host "📦 Backend setup..."
Set-Location backend
if (-not (Test-Path ".venv")) {
    python -m venv .venv
}
.\.venv\Scripts\Activate.ps1
pip install --upgrade pip
pip install -r requirements.txt

# 4) Environment variables
Set-Location ..
$env:DATABASE_URL = "postgresql+psycopg2://$DbUser:$DbPass@localhost:5432/$DbName"
$env:BACKEND_PORT = $BackendPort
$env:FRONTEND_PORT = $FrontendPort
$env:ALLOW_ORIGIN = $AllowOrigin

Write-Host "Using DATABASE_URL = $($env:DATABASE_URL)"
Confirm-Step "Continue with database migration (alembic upgrade head)?"

# 5) Database creation (optional if psql available)
if ($psqlAvailable) {
    Write-Host "🗄️ Ensuring database exists..."
    try {
        psql -U $DbUser -d $DbName -c "\q" 2>$null
    } catch {
        Write-Host "Creating database and user (requires local PostgreSQL permissions)..."
        try {
            psql -U postgres -c "DO $$BEGIN IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = '$DbUser') THEN CREATE USER $DbUser WITH PASSWORD '$DbPass'; END IF; END$$;"
            psql -U postgres -c "DO $$BEGIN IF NOT EXISTS (SELECT FROM pg_database WHERE datname = '$DbName') THEN CREATE DATABASE $DbName; END IF; END$$;"
            psql -U postgres -c "GRANT ALL PRIVILEGES ON DATABASE $DbName TO $DbUser;"
        } catch {
            Write-Warning "Could not auto-create DB/user. Ensure they exist and re-run."
        }
    }
} else {
    Write-Warning "psql not found. Skipping DB creation. Ensure '$DbName' and user '$DbUser' exist."
}

# 6) Migrations
Set-Location backend
alembic upgrade head
Set-Location ..

# 7) Frontend setup
Write-Host "🎨 Frontend setup..."
Set-Location frontend
npm ci
Set-Location ..

# 8) Final confirmation to run
Confirm-Step "Start backend and frontend now?"

# 9) Start processes in separate windows
Write-Host "🚀 Launching services..."
Start-Process powershell -ArgumentList "cd backend; .\.venv\Scripts\Activate.ps1; $env:BACKEND_PORT=$env:BACKEND_PORT; $env:ALLOW_ORIGIN=$env:ALLOW_ORIGIN; uvicorn app.main:app --host 0.0.0.0 --port $env:BACKEND_PORT --reload"
Start-Process powershell -ArgumentList "cd frontend; $env:FRONTEND_PORT=$env:FRONTEND_PORT; npm run dev -- --port $env:FRONTEND_PORT"

Write-Host "✅ Backend at http://localhost:$BackendPort, Frontend at http://localhost:$FrontendPort"