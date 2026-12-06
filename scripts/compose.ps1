# Runs Docker Compose, and the scripts that need it, with the values from
# secrets/prod.enc.yaml in their environment. Nothing decrypted is written to a
# file or printed.
# Usage: .\scripts\compose.ps1 [up|down|ps|logs|pull|stop|check|test|reload|certbot-once] [args]
$ErrorActionPreference = 'Stop'

$command = if ($args.Count) { [string]$args[0] } else { 'up' }
$rest = @($args | Select-Object -Skip 1)

# An allow-list: other commands, such as "config" or "exec", can print secrets.
$noArgs = $false
switch ($command) {
    'up' { $line = 'docker compose up -d --wait --remove-orphans' }
    'check' { $line = 'docker compose config --quiet' }
    { $_ -in 'down', 'ps', 'logs', 'pull', 'stop' } { $line = "docker compose $command" }
    'test' { $line = 'bash scripts/test.sh'; $noArgs = $true }
    'reload' { $line = 'bash scripts/reload.sh'; $noArgs = $true }
    'certbot-once' { $line = 'docker compose --profile prod run --rm certbot once'; $noArgs = $true }
    default { throw "'$command' is not allowed. Use up, down, ps, logs, pull, stop, check, test, reload or certbot-once." }
}
if ($noArgs -and $rest.Count) { throw "'$command' takes no arguments" }
# The arguments end up in a shell command line, so accept only plain ones.
foreach ($arg in $rest) {
    if ($arg -notmatch '^[A-Za-z0-9_.=-]+$') { throw "unsupported argument: $arg" }
    $line += " $arg"
}

$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $root 'secrets/prod.enc.yaml'))) {
    throw 'secrets/prod.enc.yaml not found. Create it with: sops secrets/prod.enc.yaml'
}

$path = $env:Path
Push-Location $root
try {
    if ($line.StartsWith('bash ')) {
        # Git Bash, not the "bash" of WSL.
        $git = Resolve-Path (Join-Path (git --exec-path) '..\..\..')
        $env:Path = "$git\bin;$env:Path"
    }
    sops exec-env secrets/prod.enc.yaml $line
    $code = $LASTEXITCODE
}
finally {
    Pop-Location
    $env:Path = $path
}
exit $code
