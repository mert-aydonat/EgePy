# Değişiklik Günlüğü

*English: [CHANGELOG.md](CHANGELOG.md)*

EgePy'deki tüm önemli değişiklikler bu dosyada yer alır.

Biçim [Keep a Changelog](https://keepachangelog.com/tr-TR/1.1.0/) esas alınarak hazırlanmıştır
ve proje [Anlamsal Sürümleme](https://semver.org/lang/tr/spec/v2.0.0.html) kurallarına uyar.

## [Yayımlanmamış]

## [1.1.0] - 2026-12-15

1.0.0 kullanan herkesin güncellemesi önerilir: başka programların değiştirdiği dosyalarda veri kaybı olabiliyordu.

### Düzeltilenler

- **Başka programların değiştirdiği dosyalar (sessiz veri kaybı).** Bir dosya başka bir
  program tarafından değiştirildiğinde veya yerine yenisi konduğunda sekme eski metni göstermeye
  devam ediyordu. Run diskteki yeni dosyayı çalıştırırken editör eskisini gösteriyordu; Save ise
  eski metni yeni dosyanın üzerine geri yazıyordu. EgePy artık her dosyanın açıldığı veya
  kaydedildiği andaki hâlini hatırlıyor (içeriğin SHA-256 özeti, dosya kimliği, değişiklik
  zamanı, boyut). Dosyayı şu anlarda yeniden kontrol ediyor: EgePy veya sekme öne geldiğinde,
  dosya değiştiğinde (yeniden adlandırmayla yerine yenisi konduğunda da), Run, Debug, Run Tests
  ve Save'den önce.
  - Kaydedilmemiş değişikliği olmayan sekme diskten yeniden yüklenir; durum çubuğunda kısa bir
    not çıkar. Geri Al (Undo) önceki metne döner.
  - Kaydedilmemiş değişikliği olan sekme önce sorar: **Load Disk Version** (diskteki sürümü
    yükle), **Keep Mine and Overwrite** (benimkini koru ve üzerine yaz), **Save Mine As…**
    (benimkini farklı kaydet) veya **Cancel**. Cancel iki sürümü de olduğu gibi bırakır.
  - Silinmiş veya Çöp Sepeti'ne taşınmış dosya böyle gösterilir. Save, **Re-create** (yeniden
    oluştur) veya **Save As…** seçeneklerini sunar.
  - Finder'da yeniden adlandırılan veya taşınan dosya takip edilir; Save artık eski adla bir
    kopya oluşturmaz.
  - Kaydedilmemiş değişikliği olmayan sekmede Save dosyaya hiç yazmaz. Sekme kapatmak da hiç
    yazmaz.
  - Çökmeden sonra geri yüklenen sekme, metninin dosyanın hangi sürümüne dayandığını biliyor
    (yedek o sürümün SHA-256 özetini tutuyor). Dosya EgePy kapalıyken değiştiyse ilk Save sorar.
  - Her dosya sekmesi bir dosya tanıtıcısı kullanıyor; her klasör de bir tane, o klasördeki
    sekmelerin ortak kullandığı. EgePy açılışta açık dosya sınırını yükseltiyor; çalıştırdığı
    programlar yine başlangıçtaki sınırı görüyor.

Bu sürümün bilinen sorunları: [yol haritası](docs/ROADMAP.tr.md#bilinen-sorunlar-v110).

### Değişenler

- Belgeler: EgePy'yi macOS 15 ve sonrasında ilk kez açmak için adım adım anlatım (**Bitti**'ye,
  sonra Gizlilik ve Güvenlik'te **Yine de Aç**'a tıklamak).
- Belgeler: yol haritası kısa bir [yol haritası](docs/ROADMAP.tr.md), bu değişiklik günlüğü ve
  ayrıntılı [geliştirme günlüğü](docs/DEVELOPMENT_LOG.tr.md) olarak bölündü.

## [1.0.0] - 2026-11-19

İlk sürüm.

Sürüm paketi 2026-12-04'te yayımlandı; uygulama kodu 2026-11-19'dakiyle aynı, ek olarak lisans
dosyaları (LICENSE, THIRD_PARTY_LICENSES) uygulama paketine eklendi. Kod zekâsı araçlarının
(jedi, parso, pyflakes) kullanılmayan komut satırı betikleri pakete konmadı.

### Eklenenler

- **Run ve Shell:** canlı çıktı, `input()` Shell'de cevaplanır, program bitince değişkenleri
  `>>>` isteminde kullanılabilir; Stop ve Ctrl+C her an çalışır; sıfırdan farklı çıkış kodları
  için soluk bir "Exit code" notu.
- **Python'a sadakat:** Run, Debug, Debug by Expressions ve test çalıştırıcı saf `python3` ile
  aynı stdout, stderr ve çıkış kodunu verir (155 programla test edildi).
- **Debugger:** breakpoint ve koşullu breakpoint, Step Over / Into / Out, Continue, Run to
  Cursor, Call Stack, Variables (`repr()` olarak), Watches ve duraklamış fonksiyonun içinde kod
  çalıştıran Shell; modüller ve thread'ler arasında çalışır.
- **Debug by Expressions:** Step Into ifadeden ifadeye ilerler ve her değeri yanında gösterir;
  hata veren kısım kırmızı çerçeveyle işaretlenir.
- **Hata açıklamaları:** traceback'in altında, programın gerçek değerlerini kullanan "What
  happened / Why / How to fix" kartı; yalnızca her cümlesi doğrulanabildiğinde gösterilir.
- **Lab test çalıştırıcı:** dosya başına girdi ve beklenen çıktı testleri; zaman sınırı,
  random seed, satır satır fark, paralel çalıştırma ve *Save Last Run as Test*.
- **Learning / Pro mod:** Learning tüm yardımları açar; Pro sınavdaki gibi hepsini kapatır.
  Her yardım ayrıca tek tek açılıp kapatılabilir.
- **Kod zekâsı:** otomatik tamamlama, hover dokümanı, parametre ipucu, tanıma git ve canlı
  hata kontrolü (jedi, pyflakes).
- numpy, matplotlib gibi paketler için **paket yöneticisi**.
- **Run in Terminal** (⌃⌘R): dosyayı aynı Python ve paketlerle macOS Terminal'de çalıştırır.
- **Dosyalar ve pencereler:** sekmeler, klasör gezgini, son açılan dosyalar, çökmeden sonra
  kaydedilmemiş değişiklikleri geri yükleme, açık ve koyu mod.
- İngilizce ve Türkçe belgeler: README, kullanım kılavuzu, sürüm notları.

Bu sürümün bilinen sorunları: [geliştirme günlüğü](docs/DEVELOPMENT_LOG.tr.md#bilinen-sorunlar-v10).

[Yayımlanmamış]: https://github.com/mert-aydonat/EgePy/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/mert-aydonat/EgePy/compare/v1.0...v1.1.0
[1.0.0]: https://github.com/mert-aydonat/EgePy/releases/tag/v1.0
