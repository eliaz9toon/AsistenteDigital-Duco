$ErrorActionPreference = 'Stop'

function Invoke-DucoDocker {
    & docker @args
    if ($LASTEXITCODE -ne 0) {
        throw "Docker termino con codigo $LASTEXITCODE. Revisa los mensajes anteriores."
    }
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    throw 'Instala Docker Desktop y abre una terminal nueva.'
}

Push-Location -LiteralPath $PSScriptRoot
try {
    Invoke-DucoDocker info --format '{{.OSType}}'
    Invoke-DucoDocker compose version
    $envFile = Join-Path $PSScriptRoot '.env'
    if (-not (Test-Path -LiteralPath $envFile)) {
        $sysPassword = 'Duco_' + [guid]::NewGuid().ToString('N').Substring(0, 23)
        $appPassword = 'Duco_' + [guid]::NewGuid().ToString('N').Substring(0, 23)
        $stream = [IO.File]::Open($envFile, [IO.FileMode]::CreateNew)
        try {
            $writer = New-Object IO.StreamWriter($stream)
            try {
                $writer.WriteLine("DUCO_DOCKER_SYS_PASSWORD=$sysPassword")
                $writer.WriteLine("DUCO_DOCKER_APP_PASSWORD=$appPassword")
            } finally {
                $writer.Dispose()
            }
        } finally {
            $stream.Dispose()
        }
        Write-Host 'Se creo el archivo .env con credenciales locales.'
    }

    Invoke-DucoDocker compose up --build -d --wait --wait-timeout 600 oracle ollama duco dashboard
    Invoke-DucoDocker compose run --rm --no-deps ollama-model

    $health = Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/duco/health' -TimeoutSec 10
    if ($health.service -ne 'duco-admin') { throw 'La API de Duco no respondio como se esperaba.' }
    $null = Invoke-WebRequest -UseBasicParsing -Uri 'http://127.0.0.1:6080/vnc.html' -TimeoutSec 15

    # Si la base no tiene ningun administrador (primera vez), crea uno de demostracion con una clave generada.
    $countCode = "import sys; sys.path.insert(0, '/app/admin-app'); import app; c = app.connect().cursor(); c.execute('SELECT COUNT(*) FROM USUARIOS_ADMIN'); print(c.fetchone()[0])"
    $adminCount = ($countCode | & docker compose exec -T dashboard /opt/venv/bin/python - 2>$null | Select-Object -Last 1)
    $demoLines = $null
    if ("$adminCount".Trim() -eq '0') {
        $demoLines = & docker compose exec -T dashboard /opt/venv/bin/python /app/admin-app/create_admin.py --name 'Administrador Demo' --email 'admin@duco.local' --generate
        if ($LASTEXITCODE -ne 0) { throw "No se pudo crear el administrador de demostracion: $demoLines" }
    }

    Write-Host 'Duco web: http://127.0.0.1:8765/duco'
    Write-Host 'Dashboard: http://127.0.0.1:6080/vnc.html?autoconnect=true'
    if ($demoLines) {
        Write-Host ''
        Write-Host 'Cuenta de administrador creada para esta base (guarda la clave, solo se muestra ahora):'
        Write-Host '  Usuario: admin@duco.local'
        $passLine = $demoLines | Where-Object { $_ -match 'Contrase' } | Select-Object -Last 1
        Write-Host ('  ' + ($passLine -replace '^.*?:\s*', 'Clave: '))
    } elseif ("$adminCount".Trim() -match '^\d+$') {
        Write-Host ''
        Write-Host 'La base ya tiene administradores: inicia sesion con tu cuenta.'
    }
} finally {
    Pop-Location
}
