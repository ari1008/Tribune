#!/bin/zsh
# Builds Tailnet.xcframework (iPhone, iPad, Apple TV and their simulators) next to this file. Needs Go 1.27 or later.
# Go has no tvOS: the archives are built as iOS, which is the same system underneath, then stamped as tvOS.
set -e
cd ${0:h}; here=$PWD; work=${TAILNET_BUILD:-$here/.build}; mkdir -p $work
tags=$(cat tags.txt)
build() { # name sdk target platform-number min
  local sdk=$(xcrun --sdk $2 --show-sdk-path) cc=$(xcrun --sdk $2 -f clang) flags
  flags="-isysroot $sdk -target $3"
  CGO_ENABLED=1 GOOS=ios GOARCH=arm64 CC=$cc CGO_CFLAGS=$flags CGO_LDFLAGS=$flags \
    go build -trimpath -tags $tags -ldflags "-s -w" -buildmode=c-archive -o $work/$1/libtailnet.a ./core
  if [[ $1 == tv* ]]; then
    rm -rf $work/$1/o; mkdir -p $work/$1/o; (cd $work/$1/o; ar x ../libtailnet.a; chmod u+rw *.o
      for o in *.o; do xcrun vtool -set-build-version $4 $5 $5 -replace -output $o.new $o 2>/dev/null && mv $o.new $o; done
      rm -f ../libtailnet.a; libtool -static -o ../libtailnet.a *.o 2>/dev/null)
  fi
  mkdir -p $work/$1/include; mv $work/$1/libtailnet.h $work/$1/include/
  print 'module Tailnet { header "libtailnet.h" link "tailnet" link "resolv" link framework "Security" link framework "CoreFoundation" export * }' > $work/$1/include/module.modulemap
}
build ios iphoneos arm64-apple-ios17.0 2 17.0 &
build iossim iphonesimulator arm64-apple-ios17.0-simulator 7 17.0 &
build tv appletvos arm64-apple-tvos17.0 3 17.0 &
build tvsim appletvsimulator arm64-apple-tvos17.0-simulator 8 17.0 &
wait
rm -rf Tailnet.xcframework
args=(); for s in ios iossim tv tvsim; do args+=(-library $work/$s/libtailnet.a -headers $work/$s/include); done
xcodebuild -create-xcframework $args -output Tailnet.xcframework
