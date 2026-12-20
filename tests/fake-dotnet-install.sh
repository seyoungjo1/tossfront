#!/bin/bash
# 시험용 가짜 dotnet-install.sh: --install-dir 에 가짜 dotnet 을 만든다.
# 가짜 dotnet 은 --list-sdks 에 9.0 SDK 를 답하고, publish 하면 -o 폴더에 가짜 tf(tests/fake-tf.sh 사본)를 만든다.
dir=''
while [ $# -gt 0 ]; do case "$1" in --install-dir) dir="$2"; shift ;; esac; shift; done
[ -n "$dir" ] || { echo "install-dir 없음"; exit 1; }
mkdir -p "$dir"
cat > "$dir/dotnet" << DOTNET
#!/bin/bash
case "\$1" in
    --list-sdks) echo "9.0.100 [$dir/sdk]" ;;
    publish)
        out=''; proj="\$2"; all="\$*"
        while [ \$# -gt 0 ]; do [ "\$1" = -o ] && out="\$2"; shift; done
        [ -f "\$proj/Tf.csproj" ] || { echo "프로젝트 없음: \$proj"; exit 1; }
        mkdir -p "\$out"
        cp "$FAKE_TF" "\$out/tf"; cp "$FAKE_TF" "\$out/tf.exe"; chmod +x "\$out/tf" "\$out/tf.exe"
        echo "\$all" > "\$out/publish-args"
        echo "가짜 빌드 완료" ;;
esac
DOTNET
chmod +x "$dir/dotnet"
echo "가짜 .NET SDK 설치됨: $dir"
