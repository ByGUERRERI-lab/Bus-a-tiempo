# Comprueba que ninguna clave de EMT ha quedado dentro de la version web.
$keysFile = "lib\config\emt_keys.dart"
$js = "build\web\main.dart.js"
if (-not (Test-Path $js)) { Write-Host "No existe $js"; exit 1 }
if (-not (Test-Path $keysFile)) { exit 0 }
$text = Get-Content $keysFile -Raw
$found = $false
foreach ($m in [regex]::Matches($text, "(clientId|passKey|email|password)\s*=\s*'([^']+)'")) {
  $value = $m.Groups[2].Value
  if ($value.Length -ge 4 -and (Select-String -Path $js -SimpleMatch $value -Quiet)) {
    Write-Host "PELIGRO: el dato '$($m.Groups[1].Value)' de EMT aparece dentro de la web. No se publica."
    $found = $true
  }
}
if ($found) { exit 1 }
Write-Host "OK: las claves de EMT no estan en la web."
exit 0
