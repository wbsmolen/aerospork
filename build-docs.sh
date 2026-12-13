#!/bin/bash
set -e
cd "$(dirname "$0")"
source ./script/setup.sh

./script/install-dep.sh --bundler

rm -rf .site .man
mkdir .site .man

# Edit the site synopsis in a copy. Man pages need the original CLI prefix.
cp -R ./docs/*.adoc ./docs/util ./docs/config-examples ./docs/index.html .site/
# Materialize linked assets so the deployed site is self-contained.
cp -RL ./docs/assets .site/
(
    cd .site
    sed -E -i '' '/tag::synopsis/, /end::synopsis/ s/^(aerospork | {10})//' aerospork*.adoc
    # Use system fonts. The site makes no third-party requests.
    bundler exec asciidoctor -a webfonts! ./guide.adoc ./commands.adoc ./goodies.adoc
    rm -rf ./*.adoc ./util
)

git rev-parse HEAD > .site/version.html
# A release signs the appcast just before building these docs.
if test -n "$(git status --porcelain -- . ':!updates-site/appcast.xml')"; then
    echo "git working directory is dirty" >> .site/version.html
fi

# Keep the build date in the manual header regardless of checkout timestamps.
bundler exec asciidoctor -b manpage -a docdate="$(date +%F)" -D .man ./docs/aerospork*.adoc
