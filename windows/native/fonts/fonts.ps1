# ----------------------------------------------------------------
# Recipe: Windows System & Nerd Fonts Installation
# ----------------------------------------------------------------

$fonts = @("Carlito-Regular.ttf", "Carlito-Bold.ttf", "Carlito-Italic.ttf", "Carlito-BoldItalic.ttf")
$baseUrl = "https://github.com/google/fonts/raw/main/ofl/carlito/"
foreach ($font in $fonts) {
	Invoke-WebRequest -Uri "$baseUrl$font" -OutFile $font
	Install-Font -Path ".\$font"
	Remove-Item $font
}

$interRelease = Invoke-RestMethod -Uri "https://api.github.com/repos/rsms/inter/releases/latest" -ErrorAction SilentlyContinue
$interAsset = $interRelease.assets | Where-Object { $_.name -like "Inter-*.zip" } | Select-Object -First 1
if ($interAsset -and (Get-Command Install-Font -ErrorAction SilentlyContinue)) {
	$interTmp = Join-Path $env:TEMP ("inter-fonts-" + [guid]::NewGuid().ToString("N"))
	$interZip = Join-Path $interTmp "Inter.zip"
	New-Item -ItemType Directory -Path $interTmp -Force | Out-Null
	try {
		Invoke-WebRequest -Uri $interAsset.browser_download_url -OutFile $interZip
		Expand-Archive -Path $interZip -DestinationPath $interTmp -Force
		Get-ChildItem -Path $interTmp -Recurse -Filter "Inter-*.otf" | Where-Object { $_.DirectoryName -like "*extras*otf*" } | ForEach-Object {
			Install-Font -Path $_.FullName
		}
	} finally {
		Remove-Item -Path $interTmp -Recurse -Force -ErrorAction SilentlyContinue
	}
}

if (Get-Command Install-NerdFont -ErrorAction SilentlyContinue) {
	Install-NerdFont -Name RobotoMono
	Install-NerdFont -Name JetBrainsMono
	Install-NerdFont -Name NerdFontsSymbolsOnly
}

$mesloStyles = @("Regular", "Bold", "Italic", "Bold%20Italic")
foreach ($style in $mesloStyles) {
	$fileName = "MesloLGS NF " + ($style -replace "%20", " ") + ".ttf"
	Invoke-WebRequest -Uri "https://github.com/romkatv/powerlevel10k-media/raw/master/$fileName" -OutFile $fileName
	if (Get-Command Install-Font -ErrorAction SilentlyContinue) {
		Install-Font -Path ".\$fileName"
	}
	Remove-Item $fileName -ErrorAction SilentlyContinue
}

Write-Host "✅ Fontes instaladas com sucesso no Windows!"
