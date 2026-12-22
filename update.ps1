# Checks every feed in site.json and adds new posts to writing.json.
# Existing entries are never changed or removed, so hand edits are safe.
# Works in Windows PowerShell 5.1 and PowerShell 7. Keep this file plain ASCII.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$root = $PSScriptRoot
$inv = [Globalization.CultureInfo]::InvariantCulture
$dataFile = Join-Path $root 'writing.json'

# Drops tracking parameters but keeps ones that identify a page, such as ?p=123.
function Get-CleanUrl($url) {
  $uri = [Uri]([string]$url).Trim()
  if ($uri.Scheme -notin 'http', 'https') { throw "Not a web address: '$url'" }
  $keep = @($uri.Query.TrimStart('?') -split '&' | Where-Object { $_ -and $_ -notmatch '^(utm_[^=]*|source)(=|$)' })
  $clean = $uri.GetLeftPart([UriPartial]::Path)
  if ($keep.Count) { $clean += '?' + ($keep -join '&') }
  $clean
}
# Medium shows one post under several addresses, which all end in the same id.
function Get-UrlKey($url) {
  if ($url -match '^https?://([^/]+\.)?medium\.com/.*-([0-9a-f]{8,12})/?(\?|$)') { return 'medium:' + $Matches[2] }
  ((Get-CleanUrl $url) -replace '^https?://(www\.)?', '').TrimEnd('/').ToLowerInvariant()
}
function Get-TitleKey($title) { ([string]$title -replace '[^\p{L}\p{Nd}]', '').ToLowerInvariant() }
function Get-NodeText($item, $name) {
  $node = $item.SelectSingleNode("*[local-name()='$name']")
  if ($node) { $node.InnerText.Trim() }
}

# New posts go above the first older piece in their section, so a hand-made order is kept.
function Add-Post($post) {
  $last = -1
  for ($i = 0; $i -lt $posts.Count; $i++) {
    if ($posts[$i].section -ne $post.section) { continue }
    if (-not $posts[$i].hidden -and $posts[$i].date -lt $post.date) { $posts.Insert($i, $post); return }
    $last = $i
  }
  if ($last -lt 0) { [void]$posts.Add($post) } else { $posts.Insert($last + 1, $post) }
}

$site = [IO.File]::ReadAllText((Join-Path $root 'site.json')) | ConvertFrom-Json
$parsed = [IO.File]::ReadAllText($dataFile) | ConvertFrom-Json
$posts = New-Object Collections.ArrayList
$parsed | Where-Object { $_ } | ForEach-Object { [void]$posts.Add($_) }

$added = 0; $failed = @()
foreach ($feed in @($site.feeds | Where-Object { $_ })) {
  try {
    $temp = [IO.Path]::GetTempFileName()
    try {
      Invoke-WebRequest -Uri $feed.url -OutFile $temp -UseBasicParsing -TimeoutSec 30 -UserAgent 'Mozilla/5.0 (compatible; personal-site-feed-reader)'
      $xml = New-Object Xml.XmlDocument
      $xml.XmlResolver = $null
      $xml.Load($temp)
    } finally { Remove-Item $temp -Force }

    $items = $xml.SelectNodes("//*[local-name()='item' or local-name()='entry']")
    if (-not $xml.SelectSingleNode("/*[local-name()='rss' or local-name()='feed' or local-name()='RDF']")) { throw 'The address did not return a feed.' }
    foreach ($item in $items) {
      $link = Get-NodeText $item 'link'
      if (-not $link) {
        $node = $item.SelectSingleNode("*[local-name()='link' and (not(@rel) or @rel='alternate')]")
        if ($node) { $link = $node.GetAttribute('href') }
      }
      $title = [Net.WebUtility]::HtmlDecode((Get-NodeText $item 'title'))
      $when = $null
      foreach ($field in 'pubDate', 'published', 'date', 'updated') { if (-not $when) { $when = Get-NodeText $item $field } }
      if (-not ($link -and $title -and $when)) { Write-Output "Skipped an incomplete item in $($feed.source)"; continue }

      $url = Get-CleanUrl $link
      $key = Get-UrlKey $url
      $titleKey = Get-TitleKey $title
      # The same title from a different outlet is a cross-post: keep the first one.
      $known = $posts | Where-Object {
        (Get-UrlKey $_.url) -eq $key -or ($_.source -ne $feed.source -and $titleKey -and (Get-TitleKey $_.title) -eq $titleKey)
      }
      if ($known) { continue }
      $post = [ordered]@{
        title = $title; url = $url
        date = [DateTimeOffset]::Parse($when, $inv).ToString('yyyy-MM-dd', $inv)
        source = $feed.source; section = $feed.section
      }
      if ($feed.lang) { $post.lang = $feed.lang }
      Add-Post ([pscustomobject]$post)
      $added++
      Write-Output "Added: $title"
    }
  } catch {
    $failed += $feed.source
    Write-Output "::warning::Could not read the $($feed.source) feed: $($_.Exception.Message)"
  }
}

if ($added) {
  # One line per piece keeps the change history easy to read.
  $lines = @($posts | ForEach-Object { "  " + (ConvertTo-Json -InputObject $_ -Compress) })
  $json = "[`n" + ($lines -join ",`n") + "`n]"
  [IO.File]::WriteAllText($dataFile, $json + "`n", (New-Object Text.UTF8Encoding $false))
}
if ($env:GITHUB_OUTPUT) { Add-Content -Path $env:GITHUB_OUTPUT -Value "failed=$($failed -join ', ')" }
Write-Output "$added new, $($failed.Count) feeds failed"
