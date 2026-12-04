# EgePy

*English: [README.md](README.md)*

macOS (Apple Silicon) için yerel Python editörü. SwiftUI + AppKit kabuk, Monaco editör
(WKWebView, tamamen yerel dosyalardan), gömülü CPython 3.13 (python-build-standalone, tkinter dahil).

Belgeler: [kullanım kılavuzu](docs/KULLANIM.md) · [yol haritası ve bilinen sorunlar](docs/ROADMAP.tr.md) ·
[değişiklik günlüğü](CHANGELOG.tr.md) · [geliştirme günlüğü](docs/DEVELOPMENT_LOG.tr.md)

## Derleme

Yalnızca Command Line Tools gerekir (Xcode gerekmez).

```bash
scripts/build.sh            # release derleme -> build/EgePy.app
scripts/build.sh --open     # derle ve aç
scripts/build.sh --install  # ~/Applications'a da kopyala
```

İlk derlemede `scripts/fetch_deps.sh` Monaco ve Python'u `Vendor/` altına indirir.

**Konum:** Proje `~/Developer/EgePy` altında, iCloud ile senkronize OLMAYAN bir klasörde durur
(iCloud, senkronize klasördeki paketlere xattr ekleyip kod imzasını bozuyordu). Derleme çıktısı
`~/Library/Developer/EgePy/` altına yazılır (`build` bu klasöre bir kısayoldur).
`Tests/repo_health.sh` projenin iCloud dışında olduğunu ve git'in sağlam olduğunu doğrular.

## Yedekleme

Kaynak kod GitHub'da: [github.com/mert-aydonat/EgePy](https://github.com/mert-aydonat/EgePy).
Yerel bundle yedekleri ek güvence olarak sürüyor. Her aşamanın commit'inden sonra:
```bash
scripts/backup.sh stage-1
```
Bu komut HEAD'e `stage-1` etiketi verir, tüm geçmişi tek dosyaya paketler
(`~/Documents/EgePy-Yedek/EgePy-<tarih>-stage-1.bundle`, iCloud tek dosya olarak yedekler),
paketi geçici bir klasöre geri yükleyip doğrular ve en son 5 yedeği tutar.

**Geri yükleme:**
```bash
git clone ~/Documents/EgePy-Yedek/EgePy-2026-11-18-stage-0.bundle ~/Developer/EgePy-geri
```
Ardından `cd ~/Developer/EgePy-geri && scripts/build.sh` (ilk derleme `Vendor/`'u indirir).
Belirli bir aşamaya dönmek için: `git checkout stage-0` (geri dönmek: `git checkout main`).

## Gatekeeper / karantina

EgePy bir Apple Developer ID ile imzalanmadığı ve notarize edilmediği için, indirilen kopyayı
ilk açışta macOS durdurur ("Apple … doğrulayamadı" uyarısı). İndirdiğiniz dosyaya
güveniyorsanız bunu yalnızca bir kez yaparsınız:

- **macOS 15 (Sequoia) ve sonrası:**
  1. EgePy'ye çift tıklayın. Uyarı penceresinde **Bitti**'ye tıklayın, **Çöp Sepetine Taşı**'ya
     *değil*. (Bitti uygulamayı açmadan pencereyi kapatır; bu beklenen davranıştır.)
  2. Hemen ardından **Sistem Ayarları → Gizlilik ve Güvenlik**'i açın, en alta ("Güvenlik"
     bölümü) kaydırın ve EgePy ile ilgili mesajın yanındaki **Yine de Aç**'a tıklayın.
  3. Mac parolanızı girin ve yeniden **Yine de Aç**'a tıklayın. EgePy açılır; sonraki açılışlar
     normaldir.

  Not: **Yine de Aç** düğmesi denemeden sonra yaklaşık bir saat görünür kalır;
  göremiyorsanız 1. adımı tekrarlayın.
- **macOS 14 (Sonoma):** Finder'da `EgePy.app`'e Control tuşuyla tıklayın (ya da sağ tıklayın),
  **Aç**'ı seçin, açılan pencerede yine **Aç**'a tıklayın.
- **Ya da Terminal'de** indirmenin karantina bayrağını kaldırın (yalnızca güvendiğiniz
  uygulamalar için):

  ```bash
  xattr -dr com.apple.quarantine /Applications/EgePy.app
  ```

  İpucu: `xattr -dr com.apple.quarantine ` yazın (sonunda bir boşlukla), sonra `EgePy.app`'i
  Finder'dan Terminal penceresine sürükleyin; yolu kendiliğinden yazılır. Return'e basın.

**Yerelde derlenen uygulama:** `scripts/build.sh` uygulamayı ad-hoc imzalar ve tüm xattr'ları
temizler; karantina bayrağı taşımadığı için Gatekeeper engellemez (`spctl` "rejected" demesi
ad-hoc imza için normaldir). Uygulamayı zip/AirDrop ile başka bir Mac'e taşırsanız orada
yukarıdaki adımlar gerekir.

## Mimari

| Dosya | Görev |
|---|---|
| `Sources/EgePy/AppDelegate.swift` | Pencere, menüler, araç çubuğu, kaydetmeden çıkma onayı |
| `Sources/EgePy/AppModel.swift` | Belge durumu, Run/Stop, backend yaşam döngüsü |
| `Sources/EgePy/Editor.swift` | Monaco köprüsü, `egepy://` URL şeması |
| `Sources/EgePy/Shell.swift` | Shell: çıktı + `input()`/REPL giriş bölgesi |
| `Sources/EgePy/Backend.swift` | Python süreci, JSON-lines protokolü, kare başına bütçeli olay kuyruğu |
| `Resources/Backend/egepy_backend.py` | Ayrı süreçte çalışan çalıştırıcı + REPL |

**Çıktı akışı:** Kullanıcı kodu ayrı süreçte çalışır. `sys.stdout`/`sys.stderr` tek bir sıralı
tampona yazar (stdout/stderr sırası korunur); seyrek çıktı anında, print seli ise ~8 ms /
32 KB'lık paketler hâlinde gönderilir. C düzeyindeki çıktı (fd 1/2, alt süreçler) da
yakalanır. Arayüz tarafında kuyruk her karede en fazla ~160 KB işler; çok fazla bekleyen
veri olursa okuyucu durur ve Python süreci pipe'ta bekler (sınırlı bellek, kilitlenmeyen UI).
Shell, Ayarlar'daki satır sınırını (varsayılan 10.000) aşınca en eski satırları siler; çok uzun tek satırlara karşı 4 M karakterlik bir üst sınır da vardır.

**Protokol** (`egepy_backend.py` başındaki açıklamaya bakın): olaylar `hello`, `out`,
`input_request`, `prompt`, `run_end`; komutlar `input`, `eof`, `exec`. Komutlar ayrı bir
iş parçacığında okunup kuyruğa alınır; bu sayede kod çalışırken de komut alınabilir.

**Debugger** (`Resources/Backend/egepy_debugger.py`): `sys.monitoring` (PEP 669) tabanlı,
`settrace` kullanılmaz. Yalnızca kullanıcı dosyasından derlenen kod nesnelerine *yerel* LINE
olayı açılır; stdlib/site-packages hiç olay üretmez. Breakpoint yoksa hiç olay açık değildir;
breakpoint'li kod nesnesinde diğer satırlar ilk geçişte `DISABLE` edilir. Step Over/Out,
hedefi etkilemeyecek kodu kapatır (ağır bir çağrının üzerinden adım normal hızda geçer).
Yakalanmamış hatada traceback'teki frame'lerle "post mortem" durulur.
Değişkenler tembel ve sayfalı yüklenir (`children` komutu, 100'lük sayfalar), `repr`'ler
`reprlib` ile sınırlı işle üretilir ve 300 karakterde kesilir.

Ölçüm (`Tests/bench_debugger.py`, 10⁷ iterasyon, 7 tur medyan): Run 0,153 s; Debug
(breakpoint yok / kullanılmayan fonksiyonda / aynı fonksiyonda / döngü sonrasında) 0,153–0,154 s.
10⁶ turluk döngüde hiç tutmayan koşullu breakpoint: EgePy 0,37 s, `settrace` tabanlı bdb/pdb 1,02 s.

**Gelişmiş debugger (Aşama 4):**
- *Koşullu breakpoint:* kenar boşluğuna sağ tık (veya Debug → Edit Breakpoint Condition…, ⌥⌘\\),
  örn. `i == 500`. Koşul bir kez derlenir, satır her çalıştığında frame içinde değerlendirilir;
  koşul hata verirse program durur ve nedeni Shell'de yazar. Koşullu breakpoint'ler "=" işaretlidir.
- *Watches paneli* (Variables'ın altında, ⌥⌘3): + ile ya da çift tıkla düzenlenir, Delete siler;
  editörde seçili ifade için sağ tık → Add to Watches (⇧⌘E). Duraklamışken seçili frame'de,
  program bitince programın global'lerinde değerlendirilir; değerler Variables gibi açılır.
- *Run to Cursor* (⌥⌘R, editörde sağ tık): duraklamışken o satıra kadar devam eder (tek seferlik);
  debug yokken debug'ı başlatıp doğrudan o satırda durur. Boş satır sonraki kod satırına kayar.
- *Duraklamışken Shell* (`(paused) >>>`): kod seçili frame'de çalışır; `x = 5` gerçekten programın
  değişkenini değiştirir (PEP 667), Variables/Watches yenilenir ve değişenler vurgulanır.
- *Debug by Expressions* (⌥⇧⌘R, Thonny tarzı): kullanıcının dosyaları AST ile enstrümante edilir
  (`Resources/Backend/egepy_exprs.py`): her alt ifade `__egepy_after__(__egepy_before__(id), E)`
  olur; E yine tam bir kez ve aynı sırada değerlendirilir. F7 her satırda ve her alt ifadede durur;
  değerlendirilecek ifade sarı, biten ifade yeşil çerçeveli, değeri yanında gri `→ değer` etiketiyle
  görünür. Hatada hatayı fırlatan alt ifade kırmızı çerçeveyle işaretlenir (normal Debug'da da).
  Adım atılmazken yardımcılar C fonksiyonlarıdır (`int`, `{}.get`): Python frame'i eklenmez,
  özyineleme derinliği normal çalıştırmayla aynıdır; bu modda döngüler yalnızca ~1,7 kat yavaştır.
  Değer etiketleri güvenli repr kullanır (300 karakter, 0,5 sn süre sınırı; hata veren `__repr__`
  yazılır, takılan bir kez beklenir).

| Kısayol | |
|---|---|
| ⇧⌘R | Debug (breakpoint yoksa ilk satırda durur) |
| ⌥⇧⌘R | Debug by Expressions (F7 ifade ifade ilerler) |
| ⌥⌘R | Run to Cursor |
| ⌥⌘\\ | Breakpoint koşulu düzenle |
| ⇧⌘E | Seçili ifadeyi Watches'a ekle |
| ⌃⌘Y | Continue / Pause |
| F6 / F7 / F8 | Step Over / Into / Out |
| ⌘\\ / ⇧⌘\\ | Breakpoint aç-kapa / hepsini kaldır (kenar boşluğuna tıklamak da olur) |
| ⌥⌘0 | Inspector (Call Stack + Variables) göster/gizle |
| ⇧⌘Y | Shell göster/gizle |
| ⌥⌘E / ⌥⌘1 / ⌥⌘2 / ⌥⌘3 | Editör / Call Stack / Variables / Watches göster/gizle |

**Pencere düzeni:** Paneller yerel `NSSplitView` ile kurulu (`Sources/EgePy/Layout.swift`):
boyutlar ve gizli/açık durumları hatırlanır, panel bölücüye çift tıklayınca kapanır. Debug
yokken Call Stack yalnızca başlığını gösterir; debug başlayınca hatırlanan yüksekliğine döner.
Adım butonları araç çubuğunda yalnızca debug sırasında görünür; New/Open/Save butonları
varsayılan olarak araç çubuğundadır.

## Kod zekâsı (jedi + pyflakes)

Ayrı, sürekli açık bir dil süreci (`Resources/Backend/egepy_lsp.py`) kullanıcı programından
bağımsız çalışır; program koşarken veya debug'da duraklamışken de çalışır. Gömülü araçlar
(`scripts/tools-requirements.txt`, sürüm + SHA256 sabit): jedi, parso, pyflakes →
`Resources/Tools/site-packages` (kullanıcı kodunun import yolunda görünmez).

- Otomatik tamamlama (`.` ile ve yazarken), dokümanı seçilince yüklenir
- Hover: imza + docstring · Parametre ipucu: `(` ve `,` ile
- Tanıma git: F12 veya ⌘-tık; başka dosyadaki tanımlar önizleme (peek) penceresinde
- Canlı hata kontrolü: sözdizimi hatası ve tanımsız isim kırmızı, kullanılmayan import/değişken soluk
- Ölçüm: tamamlama p50 ≈ 9 ms (sunucu), ≈ 14 ms (uygulama içi uçtan uca), numpy dahil

## Sekmeler, klasörler, çok dosya

- **Sekmeler:** ⌘T yeni sekme, ⌘W sekmeyi kapat, ⌃Tab / ⌃⇧Tab geçiş (⇧⌘] / ⇧⌘[ da olur), ⌥⌘S Save All.
  Her sekmenin geri alma geçmişi, imleci ve breakpoint'leri ayrıdır. Açık sekmeler bir sonraki açılışta geri gelir.
- **Dosya gezgini:** File → Open Folder… (⇧⌘O), göster/gizle ⌃⌘S; tek tık dosyayı sekmede açar.
- **Son açılanlar:** File → Open Recent (dosyalar ve klasörler).
- **Çok dosyalı programlar:** Çalışan dosyanın klasörü cwd ve `sys.path`'tedir; aynı klasördeki
  modüller import edilir. Run, o klasör ağacındaki kaydedilmemiş `.py` dosyalarını önce kaydeder.
  Debugger bu modüllerde de durur ve o dosyanın sekmesini açar (`sys.monitoring` PY_START ile tembel
  izleme: stdlib/paketler için yalnızca bir kez geri çağrı, sonra kapatılır).
- **Çökme koruması:** Kaydedilmemiş içerik 3 sn'de bir `~/Library/Application Support/EgePy/Backups`'a
  yazılır; normal çıkışta silinir. EgePy çökerse açılışta geri yükleme önerir.

## Hata açıklamaları

Yakalanmamış bir hatada Shell'de traceback'in altında yeni başlayanlar için sade İngilizce bir
kart çıkar: *What happened / Why / How to fix*. Açıklama, hata anındaki **gerçek değerleri**
kullanır (`Resources/Backend/egepy_explain.py`): hatalı alt ifade Python'un konum bilgisiyle
bulunur, yalnızca isimler, sabitler, sayılarla basit işlemler, `len()` ve yerleşik
kapsayıcılardan okuma hesaplanır — kullanıcı kodu asla çağrılmaz. Traceback'teki
`File "...", line N` satırları ve kartın "Go to line" bağlantısı editörde o satıra gider
(Debug post-mortem'de Call Stack frame'i de seçilir). `ModuleNotFoundError` kartı paketi
Manage Packages'ta açar.

## Paket yöneticisi (Tools → Manage Packages…, ⇧⌘P)

Gömülü Python'a pip ile paket kurar/kaldırır (Thonny'deki "Manage packages" gibi).
Paketler **uygulama paketinin dışına**, `~/Library/Application Support/EgePy/python/`
altına kurulur (`pip install --prefix`); böylece kod imzası bozulmaz ve uygulama
güncellense de paketler kalır. Backend bu `site-packages` klasörünü her Run/Debug'da
`sys.path`'e ekler. pip, `Resources/Backend/egepy_pip.py` üzerinden çalışır; listede
yalnızca EgePy'nin kendi klasöründeki paketler görünür (gömülü pip vb. kaldırılamaz).
Paket adları doğrulanır; `-` ile başlayan (pip seçeneği) girdiler reddedilir.
Ayrıntılar PyPI JSON API'sinden gelir (özet, son sürüm, ana sayfa; yeni sürüm varsa Upgrade).

matplotlib Run sırasında macOS'un yerel `macosx` arka ucuyla ayrı bir pencere açar;
`plt.show()` pencere kapanınca döner.

## Lab testleri (Aşama 5)

Araç çubuğunda Run'ın yanındaki "Run Tests" (⌘U) açık dosyanın testlerini çalıştırır; sonuçlar
Shell'in yanındaki **Tests** panelinde (⌥⌘4) ✓/✗ ile görünür. Bir test: girdi (her satır bir
`input()` cevabı), beklenen çıktı, isteğe bağlı zaman sınırı ve random seed. Testler dosyanın
yanında okunabilir JSON olarak saklanır (`lab.py` → `lab.egepy-tests.json`).

- Her test, Shell'den bağımsız ayrı bir süreçte `Resources/Backend/egepy_testrun.py` ile çalışır
  (`MPLBACKEND=Agg`, süreç grubu lideri: zaman aşımında alt süreçleriyle birlikte öldürülür).
- Varsayılan: `input()` istemleri çıktıya karışmaz, sondaki boşluklar yok sayılır, testler sırayla
  çalışır (paralel bir seçenek), zaman sınırı 5 s. Hepsi panelin ⚙ menüsünde.
- Yalnızca stdout karşılaştırılır; program çökerse test "error" olur ve traceback gösterilir.
  Girdi yetmezse "The test gave 2 inputs, but the program asked for a 3rd one" yazılır;
  kullanılmayan girdi satırları için uyarı çıkar.
- **Save Last Run as Test…**: son normal Run'da Shell'e yazılan girdiler ve çıktı, gösterilip onay
  alındıktan sonra yeni test olur.

## Learning / Pro mod (Aşama 6)

⌃⌘M ya da araç çubuğundaki 🎓/⚡ butonu modu değiştirir; durum çubuğu Learning / Pro / Custom gösterir.
**Learning** tüm yardımları açar (hata kartları, hover, parametre ipucu, otomatik tamamlama, canlı hata
kontrolü, tanıma git, Debug by Expressions). **Pro** hepsini kapatır — sınav gibi sade: yalnızca
sözdizimi renklendirme ve ham traceback; ⌃Space de çalışmaz. Settings → Assistance'ta her özellik
ayrı açılıp kapatılabilir (mod bir ön ayardır; tek bir anahtar değişince "Custom"). "Auto-close
brackets and quotes" ayrı bir ayardır, varsayılan kapalı. Geçiş anında olur, hiçbir süreç yeniden
başlamaz; çalışan bir Debug by Expressions oturumu mod değişse de sürer.

## Kısayollar

Kullanım kılavuzu ve tüm kısayollar: [docs/KULLANIM.md](docs/KULLANIM.md).

⌘R / F5 çalıştır · ⌃⌘R Run in Terminal · ⌘U testleri çalıştır · ⌃⌘M Learning/Pro · ⌘. / ⌃F2 durdur (boştayken backend'i yeniden başlatır) ·
Shell'de ⌃C KeyboardInterrupt, ⌃D EOF, ↑/↓ geçmiş · ⌘K Shell'i temizle · ⌥⌘C tüm Shell çıktısını kopyala · ⌘, Ayarlar ·
⌘+ / ⌘- / ⌘0 yazı boyutu · ⌘1 / ⌘2 editör / Shell odağı · Görünüm → Appearance: Sistem/Açık/Koyu

## Dosyalar nerede, nasıl sıfırlanır

| Ne | Nerede |
|---|---|
| Ayarlar (mod, paneller, yazı boyutu, breakpoint'ler, açık dosyalar) | `~/Library/Preferences/app.egepy.EgePy.plist` (`defaults read app.egepy.EgePy`) |
| Paket yöneticisinin kurduğu paketler | `~/Library/Application Support/EgePy/python/lib/python3.13/site-packages` |
| Kaydedilmemiş değişikliklerin çökme yedekleri | `~/Library/Application Support/EgePy/Backups` |
| Önbellek (adsız sekmelerin çalıştırma kopyaları, Run in Terminal'in `.command` dosyaları) | `~/Library/Caches/EgePy` |
| Lab testleri | programın yanında `<ad>.egepy-tests.json` |
| Proje yedekleri (git bundle) | `~/Documents/EgePy-Yedek/` |
| Derleme çıktısı | `~/Library/Developer/EgePy/build/EgePy.app` (+ `EgePy-TSan.app`, testlerin kopyaları `*-SelfTest.app`), ara çıktılar `~/Library/Developer/EgePy/swiftpm*`; projedeki `build` buna kısayoldur |
| Kurulu uygulama | `~/Applications/EgePy.app` |
| Run in Terminal izni | Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon → EgePy |

Self-test'ler kendi ayar alanını (`app.egepy.EgePy.selftest`, her koşuda sıfırlanır) kullanır;
gerçek ayarlara dokunmaz.

**Sıfırlama** (önce EgePy'den çık):
```bash
defaults delete app.egepy.EgePy
```
```bash
rm -rf ~/Library/Caches/EgePy
```
```bash
tccutil reset AppleEvents app.egepy.EgePy
```
Kurulu paketleri ve çökme yedeklerini de silmek isterseniz (geri alınamaz):
```bash
rm -rf ~/Library/Application\ Support/EgePy
```

## Testler

Hepsi tek komutla (her aşama sonunda): `scripts/test_all.sh` (`--quick`: self-test olmadan).
En önemli kural: EgePy'nin hiçbir yolu gerçek Python'dan farklı davranmaz — `Tests/fidelity_test.py`
`Tests/corpus`'taki 155 programı saf python3 ile ve EgePy'nin 7 yolunda çalıştırıp stdout, stderr ve
çıkış kodunu karşılaştırır; `Tests/values_test.py` Variables'ı `repr()` ile karşılaştırır;
`Tests/explain_suite.py` hata kartlarını 356 tuzaklı ve 114 normal programla sınar (kart ancak her
cümlesi doğrulanmışsa çıkar; emin olunamayan her durumda kart yok).

```bash
Tests/repo_health.sh
Tests/backup_test.sh
Vendor/python/bin/python3 Tests/lsp_test.py
Vendor/python/bin/python3 Tests/explain_test.py
Tests/crash_restore_test.sh
Vendor/python/bin/python3 Tests/backend_protocol_test.py
Vendor/python/bin/python3 Tests/debugger_test.py
Vendor/python/bin/python3 Tests/expr_test.py           # Debug by Expressions: anlam korunur mu
Vendor/python/bin/python3 Tests/testrun_test.py        # lab test kabuğu
Vendor/python/bin/python3 Tests/bench_debugger.py
scripts/selftest.sh                                        # varsayılan ayarlar
scripts/selftest.sh -shellMaxLines 5000 -clearShellOnRun YES
scripts/selftest.sh -assistMode pro                        # Pro modda başlar
EGEPY_SELFTEST_PACKAGES=1 scripts/selftest.sh   # + numpy/matplotlib (internet gerekir)
```

`selftest.sh` gerçek uygulamanın kendi ayar alanı olan bir kopyasını (`scripts/test_app.sh`) uçtan uca sürer: dosya aç/düzenle/kaydet, Run, stdout/stderr
sırası, `input()`, REPL, 300 bin satırlık print seli + satır sınırı, Run'da temizleme,
kopyalama, Stop (döngüde ve `input()` beklerken), Shell'i temizle. `-key value` argümanları
ayarları kalıcı olarak değiştirmeden geçersiz kılar; test, son açılan dosyanıza dokunmaz.

## Lisans

EgePy MIT lisanslıdır ([LICENSE](LICENSE)). Uygulamanın içindeki üçüncü taraf bileşenlerin lisansları: [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES).
