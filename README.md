# Galeri Temizle

Galerideki **ekran görüntülerini** ve **yinelenen / çok benzer fotoğrafları** bulur; sen seçip silersin.

## Nasıl çalışır
- Her fotoğraftan küçük bir resim alıp 64 bitlik "dHash" çıkarır, aynı boyuttaki benzer fotoğrafları gruplar.
- Her grupta en eski fotoğraf "Orijinal" olarak kalır, diğerleri önceden seçilir.
- Ekran görüntüleri klasör/dosya adından bulunur (Screenshots, Ekran görüntüsü).
- Fotoğrafa dokun: tam ekran önizleme. Önizlemeyi kapatmak için tekrar dokun veya kapat simgesini seç. İki parmakla yakınlaştır.
- Sağ üstteki işaret simgesi fotoğrafı seçer. Uzun basma da seçimi değiştirir.
- Tümünü seç, işaretleri kaldır ve ilgili listedeki hepsini sil seçenekleri bulunur. Yinelenenleri topluca silerken her gruptaki ilk/orijinal fotoğraf korunur.
- Seçili fotoğrafları alttaki düğmeden silebilirsin. Her silme işleminden önce onay istenir. Android 11+ ayrıca sistem onayı ister.

## Yöntem 1: Bilgisayarda (Flutter kuruluysa)
```bash
flutter create --project-name galeri_temizle --platforms=android .
flutter pub add photo_manager
```
`lib/main.dart` dosyasını bu projedekiyle değiştir, sonra
`android/app/src/main/AndroidManifest.xml` içinde `<application` satırından önce ekle:

```xml
<uses-permission android:name="android.permission.READ_MEDIA_IMAGES"/>
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>
```
Telefonu bağlayıp `flutter run`, APK için `flutter build apk --release`.

## Yöntem 2: Bilgisayarsız, GitHub ile APK
1. GitHub'da yeni bir repo aç, bu klasördeki her şeyi (`.github` dahil) yükle.
2. Repo → **Actions** → "Build APK" bitince **Artifacts** altından `galeri-temizle-apk` dosyasını indir.
3. APK'yı telefonda aç ve kur (bilinmeyen kaynaklara izin gerekebilir).
