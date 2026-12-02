# 1.1.4 açılışta çöküyordu: AdMob'un getirdiği WorkManager (Room 2.2.5)
# veritabanı sınıfını yansımayla (reflection) oluşturuyor; R8 tam modu
# WorkDatabase_Impl'in boş kurucusunu sildiği için uygulama açılır açılmaz
# "Failed to create an instance of androidx.work.impl.WorkDatabase" ile kapanıyordu.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-keep class androidx.work.** { *; }
-keep class androidx.room.** { *; }
-keep class androidx.startup.** { *; }
-keep class * implements androidx.startup.Initializer { <init>(); }
