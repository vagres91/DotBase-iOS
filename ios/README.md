# DotBase iPhone (Music)

iPhone'a özel SwiftUI uygulaması, iPhone 14 Pro ölçülerine göre ayarlı (iOS 17+, sadece dikey).
Masaüstü sürümle kod paylaşmaz, müzik dosyaları telefonun kendisinde durur.

## Dokunmatik

| Nerede | Hareket | Ne yapar |
|---|---|---|
| Alttaki mini bar | Sola kaydır / sağa kaydır | Sonraki / önceki şarkı |
| Alttaki mini bar | Dokun ya da yukarı kaydır | Büyük kapaklı oynatıcıyı açar |
| Büyük oynatıcı, kapak | Sola / sağa kaydır | Sonraki / önceki şarkı (kapak kayarak değişir) |
| Büyük oynatıcı, kapak | Dokun | Oynat / duraklat (duraklayınca kapak küçülür) |
| Büyük oynatıcı | Aşağı çek | Kapatır |
| Büyük oynatıcı, alt tuşlar | Lyrics · AirPlay · Up Next · About | Sözler, ses çıkışı, sıradaki şarkılar, şarkı bilgisi |
| Sözler | Bir satıra dokun | Şarkı o satıra atlar |
| Up Next | Sola kaydır / sağa kaydır / Edit ile sürükle | Kaldır / hemen sonra çal / sırala |
| Şarkı listeleri | Sağa kaydır | Play Next, Queue |
| Şarkı listeleri | Sola kaydır | Sil, playlist'e ekle |
| Şarkı listeleri | Basılı tut | Aynı işlemler menüde |
| Zaman çubuğu | Sürükle | Kalınlaşır, ileri/geri sarar (titreşimli) |

Ayrıca: arka planda çalma, kilit ekranı / Denetim Merkezi / AirPods kontrolleri, kulaklık çıkınca durma,
karıştırma, tekrar (hepsi / tek), kaldığın şarkıyı ve saniyeyi hatırlama, Most Played / Recently Added /
Never Played listeleri.

## Müzik ekleme

- Songs → sağ üstteki **+** → *Import Songs or Folder* (tek dosya, birden çok dosya ya da bütün klasör).
- Ya da Dosyalar uygulaması → *iPhone'umda* → **DotBase** klasörüne kopyala. Uygulamaya dönünce kendisi tarar.
- Dosyalar'da bir şarkıya *Paylaş → DotBase* de çalışır.
- Sözler: şarkıyla aynı adda `.lrc` (senkronlu) ya da `.txt`. Şarkının içindeki sözler de okunur.
- Kapak: şarkının içindeki kapak, yoksa klasördeki `cover.jpg` / `folder.jpg`.
- Desteklenen biçimler: mp3, m4a, aac, flac, wav, aiff, alac. (ogg/opus iOS'ta çalmaz.)

## IPA'yı almak

iOS derlemesi Mac ve Xcode ister. Bu yüzden derlemeyi GitHub yapar:

1. Projeyi GitHub'a yükle (`.github/workflows/ios.yml` dahil).
2. GitHub → **Actions** → *iOS IPA* → **Run workflow** (ya da `ios/` içinde bir şey değişip push edilince kendisi çalışır).
3. ~5–10 dk sonra işin sayfasında **Artifacts** → `DotBase-iOS-IPA` indir → içinden `DotBase-unsigned.ipa` çıkar.

IPA imzasızdır. Telefona kurarken kendi Apple ID'nle imzalanır:

- **Sideloadly** (Windows/Mac) ya da **AltStore**: IPA'yı seç, Apple ID'ni gir, kur.
- Ücretsiz Apple ID ile uygulama **7 günde bir** yenilenmeli (AltStore bunu kendisi yapar). Ücretli geliştirici hesabıyla 1 yıl.
- iPhone'da: Ayarlar → Genel → VPN ve Cihaz Yönetimi → geliştiriciye güven. iOS 16+ için ayrıca
  Ayarlar → Gizlilik ve Güvenlik → **Geliştirici Modu** açık olmalı.

## Mac'te kendin derlemek istersen

```bash
brew install xcodegen
cd ios && xcodegen generate && open DotBase.xcodeproj
```

Xcode'da Signing & Capabilities → Team'e Apple ID'ni seç, telefonu bağla, ▶.

## Yapı

| Dosya | Görev |
|---|---|
| Core/Library.swift | Dosya tarama, etiket/kapak okuma, içe aktarma, playlist ve çalma sayıları |
| Core/Player.swift | AVPlayer, sıra, karıştır/tekrar, kilit ekranı kontrolleri, kaldığı yeri hatırlama |
| Core/Lyrics.swift | .lrc / gömülü / .txt sözler (Türkçe Windows-1254 dosyalar dahil) |
| Views/MiniPlayer.swift | Alttaki bar ve kaydırma hareketleri |
| Views/FullPlayer.swift | Büyük oynatıcı, sözler, Up Next, About |
| Views/LibraryViews.swift | Songs, Albums, Artists, Playlists |
