#!/bin/sh
# Builds RNNoise (Xiph.Org, BSD, v0.1.1) as a shared library beside the server.  Usage: native/build.sh [out-folder]
set -e
cd "$(dirname "$0")"
out="${1:-../eyepatch/lib}"; mkdir -p "$out"
ext=so; [ "$(uname)" = Darwin ] && ext=dylib
${CC:-cc} -O3 -fPIC -shared -w -I rnnoise -o "$out/librnnoise.$ext" rnnoise/denoise.c rnnoise/rnn.c rnnoise/rnn_data.c rnnoise/rnn_reader.c \
  rnnoise/pitch.c rnnoise/kiss_fft.c rnnoise/celt_lpc.c -lm
