# The fingerprint kit is called from native code by name; nothing in it may be
# renamed or removed.
-keep class com.zkteco.** { *; }
-keep class cn.pda.serialport.** { *; }
-dontwarn com.zkteco.**
-dontwarn cn.pda.serialport.**
