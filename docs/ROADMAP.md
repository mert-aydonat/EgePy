# EgePy Yol Haritası

İşaretler: `[ ]` yapılmadı · `[x]` yapıldı ve test edildi · `[~]` kısmen / not var

## Her aşamanın bitiş ölçütü
Her aşama sonunda, aşama sınırında durulur (yarım aşama bırakılmaz):

- [ ] Derleme (`scripts/build.sh`) temiz
- [ ] Tüm testler yeşil: `Tests/backend_protocol_test.py`, `Tests/debugger_test.py`, `scripts/selftest.sh` (varsayılan + `-shellMaxLines 5000 -clearShellOnRun YES -appearance dark`)
- [ ] Aşamaya özel yeni testler eklendi
- [ ] Performans yeniden ölçüldü: `Tests/bench_debugger.py` (Run/Debug), print seli (selftest)
- [ ] Bu dosya güncellendi
- [ ] Git commit
- [ ] **Yedek (kalıcı kural):** `scripts/backup.sh stage-N` — HEAD'e `stage-N` etiketi verir, tüm geçmişi
      `git bundle create --all` ile `~/Documents/EgePy-Yedek/EgePy-<tarih>-stage-N.bundle` olarak kaydeder,
      paketi geçici klasöre `git clone` ile geri yükleyerek doğrular, en son 5 yedeği tutar
- [ ] DUR: Mert bey dener ve onaylar

GitHub kullanılmıyor; yedek iCloud'daki tek bundle dosyasıdır (çalışma klasörü iCloud'da değildir).

## Tamamlananlar (önceki oturumlar)
- [x] Run/Stop, `input()` destekli Shell, sıralı stdout/stderr, paketlenmiş çıktı, aç/kaydet, karanlık mod
- [x] Shell ayarları, satır sınırı, kopyalama
- [x] `sys.monitoring` debugger: breakpoint, adımlar, Call Stack, tembel Variables, post-mortem
- [x] Yerel NSSplitView arayüz, araç çubuğu, durum çubuğu
- [x] Paket yöneticisi (pip), numpy/matplotlib
- [x] İsim: EgePy, yeni ikon

---

## AŞAMA 0 – Projeyi iCloud'dan çıkar
- [x] Projeyi senkronize olmayan `~/Developer/EgePy` klasörüne KOPYALA (2.023 dosya, SHA1 ile birebir doğrulandı)
- [x] Yeni konumda derleme, testler ve git geçmişi sağlam (`git fsck --full --strict` temiz, HEAD aynı)
- [x] Eski kopyayı silmeden önce Mert bey'e sor — onaylandı, `~/Documents/PyEditor` silindi (son commit'i yeni geçmişte doğrulandı)
- [x] `.DS_Store` `.gitignore`'da ve repoda değil (zaten izlenmiyordu; `Tests/repo_health.sh` bunu sürekli denetler)
- [x] GitHub yerine yedekleme: `scripts/backup.sh` (etiket + `git bundle --all` → `~/Documents/EgePy-Yedek`, son 5 yedek)
- [x] Bundle'dan geri yükleme test edildi (script her yedekte geçici klasöre `git clone` + `git fsck` yapar; `Tests/backup_test.sh`)
- [x] Geri yükleme talimatı README'de

## AŞAMA 1 – Kod zekâsı
- [x] jedi ile otomatik tamamlama (jedi 0.20.1, gömülü; dokümanlar seçilince tembel yüklenir)
- [x] Hover'da docstring / imza
- [x] Parametre ipucu (signature help; etkin parametre vurgulu)
- [~] Tanıma git (⌘-tık / F12): aynı dosyada atlar; başka dosyalar (stdlib, numpy) salt okunur önizlemede (peek) açılır — sekmeler Aşama 3'te
- [x] jedi kullanıcı kodundan AYRI süreçte (`egepy_lsp.py`); program çalışırken ve debug'da duraklamışken de çalışır (selftest doğrular)
- [x] EgePy site-packages'taki paketler (numpy vb.) tamamlanır; paket kurulunca/kaldırılınca dil süreci yenilenir
- [x] Canlı hata kontrolü (gömülü pyflakes 4.1.0): sözdizimi hatası, tanımsız isim (kırmızı), kullanılmayan import/değişken (soluk + uyarı)
- [x] Yazmayı asla bloklamaz: lint 350 ms debounce, eski istekler sunucuda atlanır, eski lint sonucu uygulanmaz
- [x] Tamamlama tipik olarak < 100 ms — ölçüldü: sunucu p50 8,7 ms / p95 23,7 ms (numpy dahil); uygulama köprüsü uçtan uca p50 13,6 ms / p95 19,6 ms; açılıştan ~4 sn sonra ilk numpy tamamlaması 27 ms (ısınma)

## AŞAMA 2 – Hata açıklama paneli
- [x] Yakalanmamış hatada traceback'in hemen altında Shell'de kart: sade İNGİLİZCE "What happened / Why / How to fix"
- [x] Kural tabanlı, çevrimdışı (`Resources/Backend/egepy_explain.py`)
- [x] O anki gerçek değerleri kullanır (örn. "The list `scores` has 5 items (valid indexes 0–4), but you used index 5 (`i` is 5)"); hatalı alt ifade PEP 657 konumlarıyla bulunur; kullanıcı kodu (property, `__getitem__`, `__repr__`) asla çağrılmaz — testle doğrulandı
- [x] Kapsam: NameError, TypeError, ValueError, IndexError, KeyError, AttributeError, ZeroDivisionError, SyntaxError, IndentationError, UnboundLocalError, RecursionError, FileNotFoundError, ModuleNotFoundError (kartta "Install …" düğmesi Manage Packages'ı paket adıyla açar) + diğerleri için genel açıklama
- [x] Traceback satırına / "Go to line"a tıklayınca editör o satıra gider ve vurgular; debug post-mortem'de ilgili Call Stack frame'i de seçilir (şimdilik çalışan dosyanın satırları; diğer dosyalar Aşama 3 sekmeleriyle)

## AŞAMA 3 – Birden fazla dosya
- [x] Sekmeler: her sekme ayrı Monaco modeli (geri alma, imleç, breakpoint ayrı); kaydedilmemiş nokta, kapatırken soru; ⌘T yeni sekme, ⌘W sekmeyi kapat, ⌃Tab / ⌃⇧Tab geçiş (her odakta çalışır); oturum (açık sekmeler) hatırlanır
- [x] Solda gizlenebilir dosya gezgini (File → Open Folder… ⇧⌘O, ⌃⌘S göster/gizle); diskteki değişiklikleri izler (FSEvents); New Python File…, Reveal in Finder
- [x] Son açılan dosyalar ve klasörler (File → Open Recent)
- [x] Çalışan dosyanın klasörü cwd ve `sys.path`'te; aynı klasördeki modüller import edilebilir; Run, aynı klasör ağacındaki kaydedilmemiş .py dosyalarını önce kaydeder
- [x] Debugger bu modüllerde (alt paketler dahil) de durur, içlerine adım atar; durunca o dosyanın sekmesi açılır; traceback bağlantıları ve tanıma git de dosyaları sekmede açar (kütüphane dosyaları salt okunur); modüldeki 3M döngüde Run 0,048 s / Debug 0,047 s
- [x] Kaydedilmemiş değişiklikler 3 sn'de bir yedeklenir (`~/Library/Application Support/EgePy/Backups`); çökme sonrası açılışta geri yükleme önerilir — `Tests/crash_restore_test.sh` uygulamayı SIGKILL ile öldürüp doğrular

- [x] (Ek istek) New / Open / Save araç çubuğunda varsayılan olarak görünür

## AŞAMA 4 – Gelişmiş debugger
- [ ] Watch ifadeleri
- [ ] Koşullu breakpoint (örn. `i == 500`)
- [ ] İmlece kadar çalıştır (Run to Cursor)
- [ ] Duraklamışken Shell'e yazılan kod o anki frame'in değişkenleriyle çalışır
- [ ] `sys.monitoring` hız avantajı korunur; koşullu breakpoint'li benchmark eklendi
- [ ] İfade ifade adım atma: önce tasarım Mert bey'e sunulur, onaylanırsa yapılır

## AŞAMA 5 – Lab test çalıştırıcı
- [ ] Dosya için test senaryoları: stdin girdisi + beklenen çıktı
- [ ] Hepsini tek tuşla çalıştır; geçti/kaldı listesi
- [ ] Kalanlarda beklenen/gerçek fark görünümü
- [ ] Her teste zaman aşımı (sonsuz döngü takılmaz)
- [ ] Sondaki boşlukları yok sayma seçeneği
- [ ] Senaryolar dosyanın yanında: `<dosya>.egepy-tests.json`

---

## Genel kurallar
- Çalışan hiçbir özellik bozulmaz; selftest her aşamada yeşil kalır.
- Performans (Run/Debug benchmark'ı, print seli) her aşamadan sonra yeniden ölçülür.
- Emin olunmayan tasarım kararlarında Mert bey'e sorulur.

## Düzeltmeler / notlar
- Aşama 3'te bulundu: Aşama 4'teki (paket yöneticisi) "matplotlib penceresi kapanınca `plt.show()` döner" testi eski bir olay yüzünden yanlışlıkla geçiyordu. Gerçek: programın kendi `plt.close()`'u sonrası macOS arka ucu bir sonraki kullanıcı olayına kadar dönmez (matplotlib/AppKit davranışı); kullanıcı pencereyi kapatınca döner (tıklama olaydır) — otomatik doğrulanamadı. Test artık `plt.show(block=False)` + `plt.pause()` ile programın devam ettiğini doğruluyor.
- Kullanıcı programları için App Nap kapatılıyor ve program penceresine öne geçme izni veriliyor (önlem; etkisi otomatik ölçülemedi).

## Ölçüm geçmişi
| Aşama | Run (10⁷ döngü) | Debug, breakpoint yok | Print seli (300k satır) | Not |
|---|---|---|---|---|
| Başlangıç (Aşama 0 öncesi) | 0,153 s | 0,154 s | 0,35–0,39 s | önceki oturum |
| Aşama 0 | 0,158 s | 0,150 s | 0,38–0,39 s | `~/Developer/EgePy`; fark gürültü içinde |
| Aşama 1 | 0,154 s | 0,153 s | 0,39 s | + tamamlama p50 8,7 ms (sunucu) / 13,6 ms (uygulama) |
| Aşama 2 | 0,164 s | 0,152 s | 0,38 s | tamamlama 13,5 ms (uygulama); Run turu gürültülü, min 0,156 s |
| Aşama 3 | 0,164 s | 0,157 s | 0,39 s | çok dosyalı debugger (PY_START ile tembel); tamamlama 13,5 ms |
