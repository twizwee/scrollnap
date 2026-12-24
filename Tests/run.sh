#!/bin/sh
# Проверки скрипта и политики адресов на Mac, в настоящем WebKit. Около 20 секунд, часть ходит на публичные страницы Instagram без входа.
# ./Tests/run.sh          все проверки
# ./Tests/run.sh perf     только наблюдатель, фильтры и видео
set -e
cd "$(dirname "$0")"
mkdir -p ../build
swiftc -swift-version 5 -o ../build/noreels-tests main.swift reels.swift width.swift perf.swift \
  ../NoReels/InjectionScript.swift ../NoReels/URLPolicy.swift ../NoReels/AppTab.swift ../NoReels/WebStatus.swift
exec ../build/noreels-tests "$@"
