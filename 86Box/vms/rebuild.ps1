# Stop nothing, install the card's sources into the tree and build.
& "C:\Program Files\Git\bin\bash.exe" "$PSScriptRoot\..\install.sh" | Out-Null
& C:\msys64\usr\bin\bash.exe -l ("$PSScriptRoot\..\build.sh" -replace '\\', '/') 2>&1 | Select-Object -Last 3
