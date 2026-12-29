#!/bin/zsh
# build-android.sh <jniLibs folder>: builds libtailnet.so for Tribune's Android app. Needs Go 1.27 or later and the NDK.
set -e
cd ${0:h}; out=${1:?jniLibs folder}
ndk=${ANDROID_NDK:-$(ls -d ~/Library/Android/sdk/ndk/* | tail -1)}; bin=$(ls -d $ndk/toolchains/llvm/prebuilt/*/bin | head -1)
tags=$(cat tags.txt)
build() { # abi goarch compiler
  mkdir -p $out/$1
  # Pages of 16 KB, which Android 15 and later may use.
  CGO_ENABLED=1 GOOS=android GOARCH=$2 GOARM=7 CC=$bin/$3-clang go build -trimpath -tags $tags \
    -ldflags "-s -w -extldflags=-Wl,-z,max-page-size=16384,-soname,libtailnet.so" -buildmode=c-shared -o $out/$1/libtailnet.so ./core
  rm -f $out/$1/libtailnet.h
}
build arm64-v8a arm64 aarch64-linux-android24 &
build armeabi-v7a arm armv7a-linux-androideabi24 &
wait
ls -l $out/*/libtailnet.so
