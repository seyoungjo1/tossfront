# 시험용 가짜 dotnet-install.ps1: 가짜 dotnet 을 만드는 일은 fake-dotnet-install.sh 에 맡긴다.
# 설치 프로그램이 이 파일을 작업 폴더로 복사해 실행하므로, .sh 위치는 환경 변수 FAKE_DOTNET_SH 로 받는다.
param([string]$Channel, [string]$InstallDir, [switch]$NoPath)
& bash $env:FAKE_DOTNET_SH --channel $Channel --install-dir $InstallDir
exit $LASTEXITCODE
