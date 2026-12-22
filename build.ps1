# Turns site.json, content/ and writing.json into the finished pages in public/.
# Works in Windows PowerShell 5.1 and PowerShell 7. Keep this file plain ASCII.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$out = Join-Path $root 'public'
$inv = [Globalization.CultureInfo]::InvariantCulture

function Read-Text($name) { [IO.File]::ReadAllText((Join-Path $root $name)) }
function Write-Text($name, $text) {
  [IO.File]::WriteAllText((Join-Path $out $name), $text, (New-Object Text.UTF8Encoding $false))
}
function Format-Html($text) { [Net.WebUtility]::HtmlEncode([string]$text) }
function Assert-WebUrl($url) {
  if ($url -notmatch '^https?://') { throw "Not a web address: '$url'" }
}

$site = Read-Text 'site.json' | ConvertFrom-Json
$parsed = Read-Text 'writing.json' | ConvertFrom-Json
# The order in writing.json is the order on the site.
$posts = @($parsed | Where-Object { $_ -and -not $_.hidden })
$nav = @(
  @{ file = 'work.html'; label = 'Work' },
  @{ file = 'writing.html'; label = 'Writing' },
  @{ file = 'politics.html'; label = 'Politics' }
)
$languages = @{ de = 'in German'; fr = 'in French' }

function Format-Post($post) {
  Assert-WebUrl $post.url
  $label = [datetime]::ParseExact($post.date, 'yyyy-MM-dd', $inv).ToString('MMM yyyy', $inv)
  $lang = ''; $meta = Format-Html $post.source
  if ($post.lang -and $post.lang -ne $site.language) {
    $lang = " lang=`"$(Format-Html $post.lang)`""
    if ($languages[$post.lang]) { $meta += ', ' + $languages[$post.lang] }
  }
  # Reports are dated to the month, so the page never shows more precision than that.
  "<li><a href=`"$(Format-Html $post.url)`"$lang>$(Format-Html $post.title)</a><time datetime=`"$($post.date.Substring(0, 7))`">$label</time><span class=`"meta`">$meta</span></li>"
}

function Format-List($sectionId) {
  $items = @($posts | Where-Object { $_.section -eq $sectionId } | ForEach-Object { Format-Post $_ })
  if (-not $items.Count) { return '<p>Nothing here yet.</p>' }
  "<ul class=`"posts`">`n$($items -join "`n")`n</ul>"
}

function Write-Page($file, $title, $body) {
  $fullTitle = $site.name
  if ($title) { $fullTitle = "$title - $($site.name)" }
  $menu = @($nav | ForEach-Object {
    $current = ''
    if ($_.file -eq $file) { $current = ' aria-current="page"' }
    "<a href=`"$($_.file)`"$current>$($_.label)</a>"
  }) -join "`n"
  $canonical = ''
  if ($site.url) {
    $base = $site.url.TrimEnd('/')
    $full = Format-Html ($base + '/' + ($file -replace '^index\.html$', ''))
    $canonical = "<link rel=`"canonical`" href=`"$full`">`n<meta property=`"og:url`" content=`"$full`">`n<meta property=`"og:image`" content=`"$(Format-Html $base)/photo.jpg`">"
  }
  $links = @($site.links | ForEach-Object {
    Assert-WebUrl $_.url
    "<a href=`"$(Format-Html $_.url)`">$(Format-Html $_.label)</a>"
  }) -join "`n"
  # Links to other websites open in a new window; the site's own pages do not.
  $body, $links = @($body, $links) | ForEach-Object { $_ -replace '<a href="(?=https?://)', '<a target="_blank" rel="noopener" href="' }
  Write-Text $file @"
<!DOCTYPE html>
<html lang="$(Format-Html $site.language)">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$(Format-Html $fullTitle)</title>
<meta name="description" content="$(Format-Html $site.description)">
<meta property="og:title" content="$(Format-Html $fullTitle)">
<meta property="og:description" content="$(Format-Html $site.description)">
$canonical
<link rel="stylesheet" href="style.css">
</head>
<body>
<div class="page">
<header>
<a class="name" href="index.html">$(Format-Html $site.name)</a>
<nav aria-label="Main">
$menu
</nav>
</header>
<main>
$body
</main>
<footer>
$links
</footer>
</div>
</body>
</html>
"@
}

# A post with a missing or mistyped section must not vanish from the site.
$known = @($site.sections | ForEach-Object { if ($_.groups) { $_.groups.id } else { $_.id } })
foreach ($post in $posts) {
  if ($post.section -notin $known) {
    Write-Output "::warning::No section '$($post.section)', so this is listed under Other: $($post.title)"
    $post | Add-Member -NotePropertyName section -NotePropertyValue 'other' -Force
  }
}

[void](New-Item -ItemType Directory -Force $out)

$jump = @($site.sections | ForEach-Object { "<li><a href=`"#$($_.id)`">$(Format-Html $_.title)</a></li>" }) -join "`n"
$writing = "<h1>Writing</h1>`n<ul class=`"jump`">`n$jump`n</ul>"
foreach ($section in $site.sections) {
  $writing += "`n<section id=`"$($section.id)`">`n<h2>$(Format-Html $section.title)</h2>"
  if ($section.groups) {
    foreach ($group in $section.groups) { $writing += "`n<h3>$(Format-Html $group.title)</h3>`n$(Format-List $group.id)" }
  } else {
    $writing += "`n$(Format-List $section.id)"
  }
  $writing += "`n</section>"
}

Write-Page 'index.html' '' (Read-Text 'content/home.html')
Write-Page 'work.html' 'Work' (Read-Text 'content/work.html')
Write-Page 'writing.html' 'Writing' $writing
Write-Page 'politics.html' 'Politics' (Read-Text 'content/politics.html')
Copy-Item (Join-Path $root 'style.css') $out -Force
Copy-Item (Join-Path $root 'content/photo.jpg') $out -Force
# The management page. Its address and articles are only built in while there is no repository to load them from.
$config = [ordered]@{ name = $site.name; repository = [string]$site.repository; sections = $site.sections }
if (-not $site.repository) {
  $config.practice = @($parsed | Where-Object { $_ })
  $config.practicePages = [ordered]@{}
  foreach ($name in 'content/home.html', 'content/work.html', 'content/politics.html') { $config.practicePages[$name] = (Read-Text $name).Replace("`r", '') }
}
$json = (ConvertTo-Json -InputObject $config -Depth 6 -Compress).Replace('<', '\u003c')
Write-Text 'admin.html' (Read-Text 'admin.html').Replace('%%STYLE%%', (Read-Text 'style.css')).Replace('%%CONFIG%%', $json)
Write-Output "Built 4 pages with $($posts.Count) pieces of writing"
