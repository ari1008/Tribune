
# The sound decoders: Media3 finds the renderer by its name, and the native code calls back by name.
-keep class androidx.media3.decoder.ffmpeg.FfmpegAudioRenderer { <init>(...); }
-keep,includedescriptorclasses class androidx.media3.decoder.ffmpeg.** { native <methods>; }
-keep,includedescriptorclasses class androidx.media3.decoder.ffmpeg.FfmpegAudioDecoder { private java.nio.ByteBuffer growOutputBuffer(androidx.media3.decoder.SimpleDecoderOutputBuffer, int); }

# The private network's node: its native code is found by name.
-keep class com.ari1008.tribune.tailnet.Node { native <methods>; }
