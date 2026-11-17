# PyEditor

macOS (Apple Silicon) için yerel Python editörü. SwiftUI + AppKit kabuk, Monaco editör
(WKWebView, tamamen yerel dosyalardan), gömülü CPython 3.13 (python-build-standalone, tkinter dahil).

## Derleme

Yalnızca Command Line Tools gerekir (Xcode gerekmez).

```bash
scripts/build.sh            # release derleme -> build/PyEditor.app
scripts/build.sh --open     # derle ve aç
scripts/build.sh --install  # ~/Applications'a da kopyala
```

İlk derlemede `scripts/fetch_deps.sh` Monaco ve Python'u `Vendor/` altına indirir.

**Not:** Proje klasörü iCloud Drive ile senkronize olduğu için derleme çıktısı
`~/Library/Developer/PyEditor/` altına yazılır (`build` bu klasöre bir kısayoldur).
iCloud, senkronize klasördeki paketlere xattr ekleyip kod imzasını bozuyordu.

## Gatekeeper / karantina

Uygulama ad-hoc imzalanır ve tüm xattr'lar temizlenir; yerelde derlenen uygulama
karantina bayrağı taşımadığı için Gatekeeper engellemez (`spctl` "rejected" demesi
ad-hoc imza için normaldir). Uygulamayı zip/AirDrop ile başka bir Mac'e taşırsanız orada:

```bash
xattr -dr com.apple.quarantine /Applications/PyEditor.app
```

## Mimari

| Dosya | Görev |
|---|---|
| `Sources/PyEditor/AppDelegate.swift` | Pencere, menüler, araç çubuğu, kaydetmeden çıkma onayı |
| `Sources/PyEditor/AppModel.swift` | Belge durumu, Run/Stop, backend yaşam döngüsü |
| `Sources/PyEditor/Editor.swift` | Monaco köprüsü, `pyeditor://` URL şeması |
| `Sources/PyEditor/Shell.swift` | Shell: çıktı + `input()`/REPL giriş bölgesi |
| `Sources/PyEditor/Backend.swift` | Python süreci, JSON-lines protokolü, kare başına bütçeli olay kuyruğu |
| `Resources/Backend/pyeditor_backend.py` | Ayrı süreçte çalışan çalıştırıcı + REPL |

**Çıktı akışı:** Kullanıcı kodu ayrı süreçte çalışır. `sys.stdout`/`sys.stderr` tek bir sıralı
tampona yazar (stdout/stderr sırası korunur); seyrek çıktı anında, print seli ise ~8 ms /
32 KB'lık paketler hâlinde gönderilir. C düzeyindeki çıktı (fd 1/2, alt süreçler) da
yakalanır. Arayüz tarafında kuyruk her karede en fazla ~160 KB işler; çok fazla bekleyen
veri olursa okuyucu durur ve Python süreci pipe'ta bekler (sınırlı bellek, kilitlenmeyen UI).
Shell, Ayarlar'daki satır sınırını (varsayılan 10.000) aşınca en eski satırları siler; çok uzun tek satırlara karşı 4 M karakterlik bir üst sınır da vardır.

**Protokol** (`pyeditor_backend.py` başındaki açıklamaya bakın): olaylar `hello`, `out`,
`input_request`, `prompt`, `run_end`; komutlar `input`, `eof`, `exec`. Komutlar ayrı bir
iş parçacığında okunup kuyruğa alınır; bu sayede kod çalışırken de komut alınabilir.

**Debugger** (`Resources/Backend/pyeditor_debugger.py`): `sys.monitoring` (PEP 669) tabanlı,
`settrace` kullanılmaz. Yalnızca kullanıcı dosyasından derlenen kod nesnelerine *yerel* LINE
olayı açılır; stdlib/site-packages hiç olay üretmez. Breakpoint yoksa hiç olay açık değildir;
breakpoint'li kod nesnesinde diğer satırlar ilk geçişte `DISABLE` edilir. Step Over/Out,
hedefi etkilemeyecek kodu kapatır (ağır bir çağrının üzerinden adım normal hızda geçer).
Yakalanmamış hatada traceback'teki frame'lerle "post mortem" durulur.
Değişkenler tembel ve sayfalı yüklenir (`children` komutu, 100'lük sayfalar), `repr`'ler
`reprlib` ile sınırlı işle üretilir ve 300 karakterde kesilir.

Ölçüm (`Tests/bench_debugger.py`, 10⁷ iterasyon, 7 tur medyan): Run 0,153 s; Debug
(breakpoint yok / kullanılmayan fonksiyonda / aynı fonksiyonda / döngü sonrasında) 0,153–0,154 s.

| Kısayol | |
|---|---|
| ⇧⌘R | Debug (breakpoint yoksa ilk satırda durur) |
| ⌃⌘Y | Continue / Pause |
| F6 / F7 / F8 | Step Over / Into / Out |
| ⌘\\ / ⇧⌘\\ | Breakpoint aç-kapa / hepsini kaldır (kenar boşluğuna tıklamak da olur) |
| ⌥⌘0 | Inspector (Call Stack + Variables) göster/gizle |
| ⇧⌘Y | Shell göster/gizle |
| ⌥⌘E / ⌥⌘1 / ⌥⌘2 | Editör / Call Stack / Variables göster/gizle |

**Pencere düzeni:** Paneller yerel `NSSplitView` ile kurulu (`Sources/PyEditor/Layout.swift`):
boyutlar ve gizli/açık durumları hatırlanır, panel bölücüye çift tıklayınca kapanır. Debug
yokken Call Stack yalnızca başlığını gösterir; debug başlayınca hatırlanan yüksekliğine döner.
Adım butonları araç çubuğunda yalnızca debug sırasında görünür; New/Open/Save butonları
sağ tık → "Customize Toolbar…" ile eklenebilir.

## Kısayollar

⌘R / F5 çalıştır · ⌘. / ⌃F2 durdur (boştayken backend'i yeniden başlatır) ·
Shell'de ⌃C KeyboardInterrupt, ⌃D EOF, ↑/↓ geçmiş · ⌘K Shell'i temizle · ⌥⌘C tüm Shell çıktısını kopyala · ⌘, Ayarlar ·
⌘+ / ⌘- / ⌘0 yazı boyutu · ⌘1 / ⌘2 editör / Shell odağı · Görünüm → Appearance: Sistem/Açık/Koyu

## Testler

```bash
Vendor/python/bin/python3 Tests/backend_protocol_test.py
Vendor/python/bin/python3 Tests/debugger_test.py
Vendor/python/bin/python3 Tests/bench_debugger.py
scripts/selftest.sh                                        # varsayılan ayarlar
scripts/selftest.sh -shellMaxLines 5000 -clearShellOnRun YES
```

`selftest.sh` gerçek uygulamayı uçtan uca sürer: dosya aç/düzenle/kaydet, Run, stdout/stderr
sırası, `input()`, REPL, 300 bin satırlık print seli + satır sınırı, Run'da temizleme,
kopyalama, Stop (döngüde ve `input()` beklerken), Shell'i temizle. `-key value` argümanları
ayarları kalıcı olarak değiştirmeden geçersiz kılar; test, son açılan dosyanıza dokunmaz.
