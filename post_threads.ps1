# Threads publisher (Threads API). Reads the post text from threads_text.txt.
# A matching threads_image.txt marker attaches the Instagram contact card by default.
# A second marker line of "standalone" selects threads_cover.jpg.
# Token comes from the THREADS_TOKEN environment variable, or you are asked to type it (hidden).
# -Yes skips the confirmation prompt (used by GitHub Actions).
param([switch]$Yes)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$base = "https://graph.threads.net/v1.0"

$token = $env:THREADS_TOKEN
if (-not $token) {
    $sec = Read-Host "Threads access token" -AsSecureString
    $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}

$text = (Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot "threads_text.txt")).Trim()
if (-not $text) { throw "threads_text.txt is empty." }
if ($text.Length -gt 500) { throw "Text is $($text.Length) chars; Threads allows at most 500." }

$media = @{ media_type = "TEXT"; text = $text }
$imageMarkerPath = Join-Path $PSScriptRoot "threads_image.txt"
if (Test-Path -LiteralPath $imageMarkerPath -PathType Leaf) {
    $orderKey = (Get-Content -LiteralPath (Join-Path $PSScriptRoot "publish_threads.txt") -Raw -Encoding UTF8).Trim()
    $marker = ([string](Get-Content -LiteralPath $imageMarkerPath -Raw -Encoding UTF8)).Trim() -split "\r?\n"
    if ($marker[0] -and $marker[0] -ceq $orderKey) {
        if ($marker.Count -eq 2 -and $marker[1] -ceq "standalone") {
            $imagePath = "threads_cover.jpg"
        } elseif ($marker.Count -eq 1) {
            $manifest = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot "cards_jpg/card_count.txt") -Encoding UTF8)
            if ($manifest.Count -ne 2 -or $manifest[0] -cne $orderKey -or $manifest[1] -ne "6") {
                throw "The Instagram contact card for this Threads post is missing."
            }
            $imagePath = "cards_jpg/card_6.jpg"
        } else {
            throw "The Threads image marker has an invalid format."
        }
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $imagePath) -PathType Leaf)) {
            throw "The image for this Threads post is missing: $imagePath"
        }
        $ref = if ($env:GITHUB_SHA) { $env:GITHUB_SHA } else { "main" }
        $media.media_type = "IMAGE"
        $media.image_url = "https://raw.githubusercontent.com/saiby1300-sketch/leejongrim/$ref/$imagePath"
    }
}

function Invoke-TH($method, $path, $params) {
    $params["access_token"] = $token
    $pairs = $params.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))" }
    $qs = $pairs -join "&"
    if ($method -eq "GET") {
        return Invoke-RestMethod -Method Get -Uri "$base/$path`?$qs"
    }
    return Invoke-RestMethod -Method Post -Uri "$base/$path" -Body ([Text.Encoding]::UTF8.GetBytes($qs)) -ContentType "application/x-www-form-urlencoded; charset=utf-8"
}

$me = Invoke-TH "GET" "me" @{ fields = "id,username" }
Write-Host "Account : @$($me.username)"
Write-Host "Length  : $($text.Length) chars"
if ($media.image_url) { Write-Host "Image   : $imagePath" }
Write-Host "Text    :"
Write-Host $text
Write-Host ""
if (-not $Yes) {
    $ans = Read-Host "Publish this post publicly now? (yes/no)"
    if ($ans -ne "yes") { Write-Host "Cancelled."; exit }
}

$c = Invoke-TH "POST" "me/threads" $media
if (-not $c.id) { throw "Threads did not return a media container ID." }
if ($media.image_url) {
    Start-Sleep -Seconds 30
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        $container = Invoke-TH "GET" $c.id @{ fields = "status,error_message" }
        if ($container.status -eq "FINISHED") { break }
        if ($container.status -ne "IN_PROGRESS") {
            throw "Threads image container status: $($container.status) $($container.error_message)"
        }
        if ($attempt -eq 5) { throw "Timed out waiting for the Threads image container." }
        Start-Sleep -Seconds 60
    }
} else {
    Start-Sleep -Seconds 3
}
$pub = Invoke-TH "POST" "me/threads_publish" @{ creation_id = $c.id }
if (-not $pub.id) { throw "Threads did not return a published media ID." }
Write-Host "Published. Post id: $($pub.id)"
$link = Invoke-TH "GET" $pub.id @{ fields = "permalink" }
Write-Host $link.permalink
