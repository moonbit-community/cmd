#!/bin/sh
set -eu
export LANG=C
export LC_ALL=C
export PATH=/oracle/bin

base64 --version | head -n1
cmp --version | head -n1
sed --version | head -n1
patch --version | head -n1
gzip --version | head -n1
tar --version | head -n1
zip -v | head -n2 | tail -n1
unzip -v | head -n1
hexdump --version | head -n1
column --version | head -n1
rev --version | head -n1
strings --version | head -n1
tree --version | head -n1
tput -V
free -V
find --version | head -n1
xargs --version | head -n1
awk --version | head -n1
grep --version | head -n1
rg --version | head -n1
typst --version
wget --version | head -n1
curl --version | head -n1
make --version | head -n1
jq --version
xxd -v 2>&1
printf 'sh oracle: POSIX.1-2024 via '
printf '%s\n' 'dash 0.5.12 (source sha256 0d632f6b945058d84809cac7805326775bd60cb4a316907d0bd4228ff7107154)'
printf '%s\n' 'jqlog oracle: bobzhang/jqlog@0.1.0 06a529211343c773d30d2c3aa0231a2456665b7a'
