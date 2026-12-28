-dontwarn kotlin.time.**
-dontwarn org.kxml2.**
-dontwarn org.xmlpull.v1.**
-dontwarn com.google.auth.oauth2.**
-dontwarn com.google.api.client.**

# flutter_local_notifications stores scheduled notifications with Gson (#43).
# Rules from Gson's Android example, plus the plugin's model classes.
-keepattributes Signature
-keepattributes *Annotation*
-dontwarn sun.misc.**
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
-keepclassmembers,allowobfuscation class * {
  @com.google.gson.annotations.SerializedName <fields>;
}
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken
-keep class com.dexterous.** { *; }
