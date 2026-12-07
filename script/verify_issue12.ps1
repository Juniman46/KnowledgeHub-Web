$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
$env:WEB_PORT = '3012'
$env:MAILPIT_PORT = '8032'
$logDirectory = Join-Path (Get-Location) 'tmp/issue12-logs'
New-Item -ItemType Directory -Force $logDirectory | Out-Null
function Invoke-Verification {
  param([string]$Name, [string[]]$DockerArgs)
  & docker --context desktop-linux compose -p narehub-issue12 @DockerArgs 2>&1 | Tee-Object (Join-Path $logDirectory ($Name + '.log'))
  if ($LASTEXITCODE -ne 0) { throw "$Name failed: $LASTEXITCODE" }
}
Invoke-Verification -Name 'test-db' -DockerArgs @('exec', '-T', '-e', 'RAILS_ENV=test', 'web', 'bin/rails', 'db:prepare')
Invoke-Verification -Name 'rspec-focused' -DockerArgs @('exec', '-T', 'web', 'bundle', 'exec', 'rspec', 'spec/requests/consultations_spec.rb')
Invoke-Verification -Name 'rspec-full' -DockerArgs @('exec', '-T', 'web', 'bundle', 'exec', 'rspec')
Invoke-Verification -Name 'rubocop' -DockerArgs @('exec', '-T', 'web', 'bundle', 'exec', 'rubocop')
