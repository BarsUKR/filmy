<# :
@echo off
chcp 65001 >nul
set "FILM=%~1"
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([IO.File]::ReadAllText($env:SELF,[Text.Encoding]::UTF8))"
echo.
pause
exit /b
#>
$film = $env:FILM
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (-not $film) { Write-Host 'Перетащите файл фильма на значок film_to_mp4.bat'; return }
if (-not (Test-Path -LiteralPath $film)) { Write-Host "Файл не найден: $film"; return }

if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
  Write-Host 'Нужна бесплатная программа ffmpeg. Устанавливаю через winget...'
  winget install --id Gyan.FFmpeg -e --accept-source-agreements --accept-package-agreements
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
  if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) { Write-Host 'Закройте это окно и перетащите файл ещё раз.'; return }
}

$info = (& ffprobe -v error -show_streams -of json $film | Out-String) | ConvertFrom-Json
$video = $info.streams | Where-Object { $_.codec_type -eq 'video' -and $_.codec_name -notin 'mjpeg','png' } | Select-Object -First 1
if (-not $video) { Write-Host 'В файле нет видео.'; return }

# звук: спрашиваем, если дорожек несколько
$audio = @($info.streams | Where-Object { $_.codec_type -eq 'audio' })
$pick = 0
if ($audio.Count -gt 1) {
  Write-Host 'Звуковые дорожки:'
  for ($i = 0; $i -lt $audio.Count; $i++) {
    $a = $audio[$i]
    Write-Host ("  {0}. {1}  {2}  каналов: {3}  {4}" -f ($i + 1), $a.tags.language, $a.codec_name, $a.channels, $a.tags.title)
  }
  $answer = Read-Host 'Номер дорожки (Enter = 1)'
  $n = 0
  if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $audio.Count) { $pick = $n - 1 }
}

# картинка: до 1080p, HDR переводим в обычные цвета
$vf = "scale='min(1920,iw)':-2:flags=lanczos"
if ($video.color_transfer -in 'smpte2084','arib-std-b67') {
  Write-Host 'Фильм в HDR, перевожу в обычные цвета.'
  $vf += ",zscale=tin=$($video.color_transfer):pin=bt2020:min=bt2020nc:rin=tv:t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv"
}
$vf += ',format=yuv420p'

$out = Join-Path ([IO.Path]::GetDirectoryName($film)) ([IO.Path]::GetFileNameWithoutExtension($film) + ' 1080p.mp4')
$common = @('-hide_banner','-loglevel','warning','-stats','-y','-i',$film,'-map',"0:$($video.index)")
if ($audio.Count) { $common += @('-map',"0:$($audio[$pick].index)",'-c:a','aac','-b:a','256k','-ac','2','-af','aresample=ocl=stereo:rematrix_maxval=1,volume=1.4,alimiter=limit=0.84:attack=10:release=200:level=disabled') }
$common += @('-sn','-dn','-map_chapters','-1')
$gpu = @('-vf',$vf,'-c:v','h264_nvenc','-preset','p5','-rc','vbr','-cq','21','-b:v','0','-maxrate','14M','-bufsize','28M','-profile:v','high')
$cpu = @('-vf',$vf,'-c:v','libx264','-preset','veryfast','-crf','20','-maxrate','14M','-bufsize','28M')

Write-Host "Готовлю: $out"
Write-Host 'Исходный файл не меняется. Окно не закрывайте.'
# обычное видео браузер и так понимает: его только копируем, переделываем один звук
$ready = $video.codec_name -eq 'h264' -and $video.pix_fmt -in 'yuv420p','yuvj420p' -and [int]$video.width -le 1920
if ($ready) {
  Write-Host 'Видео уже подходит, переделываю только звук. Это быстро.'
  & ffmpeg @common -c:v copy -movflags +faststart $out
}
if (-not $ready -or $LASTEXITCODE -ne 0) { & ffmpeg @common @gpu -movflags +faststart $out }
if ($LASTEXITCODE -ne 0) {
  Write-Host 'Видеокарта не справилась, пробую процессором (дольше)...'
  & ffmpeg @common @cpu -movflags +faststart $out
}
if ($LASTEXITCODE -eq 0) { Write-Host "ГОТОВО: $out" } else { Write-Host 'Не получилось. Пришлите текст из этого окна.' }
