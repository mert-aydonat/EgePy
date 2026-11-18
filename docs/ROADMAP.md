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
- [x] Watch ifadeleri: Watches paneli (yerinde düzenleme, Delete, sağ tık menüsü, editörden "Add to Watches"); duraklamışken seçili frame'de, program bitince global'lerde değerlendirilir; hatalar değer olarak gösterilir; değerler açılabilir; liste hatırlanır
- [x] Koşullu breakpoint (örn. `i == 500`): kenar boşluğuna sağ tık / ⌥⌘\\; "=" işaretli; duraklamışken değiştirilebilir; koşul hatası programı durdurup nedenini yazar; dosya başına hatırlanır
- [x] İmlece kadar çalıştır (Run to Cursor, ⌥⌘R / sağ tık): tek seferlik; boş satır sonraki kod satırına kayar; debug yokken giriş durağı olmadan başlatır
- [x] Duraklamışken Shell (`(paused) >>>`) seçili frame'de çalışır; atamalar gerçek değişkeni değiştirir (PEP 667), değişenler vurgulanır; ⌃C ve `exit()` oturumu bozmaz
- [x] `sys.monitoring` hız avantajı korundu; koşullu breakpoint'li benchmark: 10⁶ döngü EgePy 0,37 s vs bdb/pdb (`settrace`) 1,02 s (Run 0,015 s)
- [x] İfade ifade adım atma (tasarım sunuldu, Mert bey şartlarla onayladı) — Debug by Expressions (⌥⇧⌘R):
  - [x] Anlam birebir korunur: and/or kısa devre, `a if c else b`, zincirli karşılaştırma, `+=`, atama hedefleri, walrus, comprehension, lambda, f-string, generator/yield/async, try/except/with/match/sınıf/super/dekoratör — `Tests/expr_test.py` her biri için Run çıktısı = devam eden çıktı = HER ifadede F7 ile adım adım çıktı (traceback ve hata açıklaması dahil)
  - [x] Özyineleme sınırı değişmez: fact(900) çalışır, ulaşılabilen en büyük derinlik normal Run ile aynı (994); 900 seviye derinde durup adım atılabilir
  - [x] Hatayı fırlatan alt ifade kırmızı çerçeveli (normal Debug'da da); traceback'te yardımcı fonksiyon görünmez, açıklama paneli aynı
  - [x] F7 kendi fonksiyonlarına (ve kendi modüllerine) girer, kütüphanelere girmez
  - [x] Değer etiketleri güvenli repr: boyut ve süre sınırlı (0,5 sn); hata veren/takılan `__repr__` çökertmez
  - [x] `int(input())` ortasında giriş, Stop ve ⌃C sorunsuz (ve ⌃C traceback'i normal modla aynı)

## AŞAMA 5 – Lab test çalıştırıcı
- [x] Dosya için test senaryoları: girdi (her satır bir `input()` cevabı) + beklenen çıktı; ad, isteğe bağlı zaman sınırı ve random seed
- [x] Hepsini tek tuşla çalıştır (araç çubuğunda Run'ın yanında "Run Tests", ⌘U — editör odaktayken de); ✓/✗/⚠/⏱ listesi, her testin yanında tek başına çalıştırma
- [x] Kalanlarda beklenen/gerçek satır satır fark görünümü (sondaki boşluklar "·" ile görünür); hata veren testte traceback
- [x] Her teste zaman aşımı (varsayılan 5 s); program ve başlattığı alt süreçler süreç grubuyla öldürülür
- [x] Sondaki boşlukları yok sayma seçeneği (varsayılan açık)
- [x] Senaryolar dosyanın yanında: `lab.py` → `lab.egepy-tests.json` (okunabilir JSON)
- [x] (Ek) Gizlenip açılabilen Tests paneli (Shell'in yanında, ⌥⌘4); testi olmayan dosyada ⌘U paneli açıp ilk testi eklemeye yönlendirir
- [x] (Ek) "Save Last Run as Test…": normal Run'da Shell'e yazılan girdiler ve çıktı, önce gösterilip onay alınarak teste dönüşür
- [x] (Ek) `input()` istem metinlerini çıktıdan hariç tutma seçeneği (varsayılan açık); backend `input_request` ile istem metnini de gönderir
- [x] (Ek) Testler varsayılan olarak sırayla çalışır; paralel (en fazla 4) bir seçenek
- [x] (Ek) Girdi yetmezse açık mesaj ("The test gave 2 inputs, but the program asked for a 3rd one"); girdi bitene kadar okuyan programlar yine çalışır; kullanılmayan girdi satırları için uyarı
- [x] (Ek) Test başına random seed (`random.seed(değer)` program başlamadan)
- [x] Öğrenme/Pro mod: Aşama 6'da bağlandı — test çalıştırıcı iki modda da çalışır (Pro'da açıklayıcı mesajlar gizli, yalnızca durum + traceback)

## AŞAMA 6 – Learning / Pro mod
- [x] Geçiş: araç çubuğunda mod butonu (🎓 Learning / ⚡ Pro) + ⌃⌘M (hiçbir kısayolla ve Monaco ile çakışmaz; editör odaktayken de çalışır), View menüsünde "Switch to … Mode"; seçim kapanıp açılınca hatırlanır
- [x] Durum çubuğunda gösterge: Learning / Pro / Custom (tıklayınca mod değişir)
- [x] Learning: hata açıklama kartı, hover dokümanı, parametre ipucu, otomatik tamamlama, canlı hata kontrolü, tanıma git açık; Debug by Expressions menüde
- [x] Pro (sınav gibi sade): hepsi kapalı; ⌃Space (ve ⌘I, ⌥Esc) hiçbir şey açmaz; dil sürecine istek gitmez; yalnızca sözdizimi renklendirme ve ham traceback; normal Debug'daki kırmızı alt ifade çerçevesi de kapalı; test panelinde yalnızca durum + traceback; Debug by Expressions menüde gizli (kısayolu da çalışmaz)
- [x] İki modda da: Run, normal debugger (breakpoint, step, Call Stack, Variables, Watches), Shell, test çalıştırıcı, paket yöneticisi — tüm self-test Pro modda başlatılarak da geçti (`-assistMode pro`)
- [x] Ayarlar → Assistance: her özellik ayrı anahtar; mod bunların ön ayarı; tek bir anahtar değişince gösterge "Custom"
- [x] Yeni ayar: "Auto-close brackets and quotes" (Monaco autoClosingBrackets/Quotes), varsayılan kapalı, modlardan bağımsız (gerçek tuşlamayla tarayıcıda da doğrulandı)
- [x] Debug by Expressions çalışırken mod değişirse oturum bozulmaz; menü değişikliği oturum bitince uygulanır
- [x] Geçiş anında: uygulama, backend ya da dil süreci yeniden başlatılmaz (self-test backend PID'ini kontrol eder)

---

## Genel kurallar
- Çalışan hiçbir özellik bozulmaz; selftest her aşamada yeşil kalır.
- Performans (Run/Debug benchmark'ı, print seli) her aşamadan sonra yeniden ölçülür.
- Emin olunmayan tasarım kararlarında Mert bey'e sorulur.

## Düzeltmeler / notlar
- Aşama 3'te bulundu: Aşama 4'teki (paket yöneticisi) "matplotlib penceresi kapanınca `plt.show()` döner" testi eski bir olay yüzünden yanlışlıkla geçiyordu. Gerçek: programın kendi `plt.close()`'u sonrası macOS arka ucu bir sonraki kullanıcı olayına kadar dönmez (matplotlib/AppKit davranışı); kullanıcı pencereyi kapatınca döner (tıklama olaydır) — otomatik doğrulanamadı. Test artık `plt.show(block=False)` + `plt.pause()` ile programın devam ettiğini doğruluyor.
- Aşama 4: Debug by Expressions'ta yardımcılar adım atılmazken C fonksiyonlarıdır; F7 ile ifade adımı başlamadan önce *zaten değerlendirilmekte olan* dış ifadelerin (örn. bir fonksiyonun içindeki breakpoint'te durulduğunda çağıran satır) sonuç etiketleri gösterilmez; adım bir sonraki satırdan devam eder.
- Aşama 4: Self-test'te arka plandaki pencerede F7 tuş olayları WebKit tarafından zaman zaman geciktirildi; tuş yolu debugger senaryosunda test ediliyor, ifade senaryosu komutu doğrudan gönderiyor.
- Aşama 5: ⌘U, Monaco'nun kendi kısayolu ("cursor undo") olduğu için editör odaktayken menüye hiç ulaşmıyordu; pencere düzeyinde yakalanıyor (self-test bunu yakaladı).
- Aşama 5: Program çökerse test "error" olur (yalnızca stdout karşılaştırılır, stderr/traceback ayrıca gösterilir) — onaylanan varsayılan.
- Aşama 6: Self-test kullanıcının kayıtlı modunu okumaz/yazmaz (ayrı, geçici bir ayar deposu; varsayılan Learning, `-assistMode pro` ile Pro). Monaco'nun otomatik kapatması yalnızca gerçek tuşlamada çalıştığı için uygulama içi test ayarın Monaco'ya ulaştığını doğrular; gerçek tuşlama tarayıcıda ayrıca denendi.
- Kullanıcı programları için App Nap kapatılıyor ve program penceresine öne geçme izni veriliyor (önlem; etkisi otomatik ölçülemedi).

## Ölçüm geçmişi
| Aşama | Run (10⁷ döngü) | Debug, breakpoint yok | Print seli (300k satır) | Not |
|---|---|---|---|---|
| Başlangıç (Aşama 0 öncesi) | 0,153 s | 0,154 s | 0,35–0,39 s | önceki oturum |
| Aşama 0 | 0,158 s | 0,150 s | 0,38–0,39 s | `~/Developer/EgePy`; fark gürültü içinde |
| Aşama 1 | 0,154 s | 0,153 s | 0,39 s | + tamamlama p50 8,7 ms (sunucu) / 13,6 ms (uygulama) |
| Aşama 2 | 0,164 s | 0,152 s | 0,38 s | tamamlama 13,5 ms (uygulama); Run turu gürültülü, min 0,156 s |
| Aşama 3 | 0,164 s | 0,157 s | 0,39 s | çok dosyalı debugger (PY_START ile tembel); tamamlama 13,5 ms |
| Aşama 4 | 0,160 s | 0,151 s | 0,37–0,38 s | koşullu bp (10⁶): 0,37 s vs bdb 1,02 s; Debug by Expressions adımsız 0,025 s (Run 0,015 s); tamamlama 13,4 ms |
| Aşama 5 | 0,154 s | 0,149 s | 0,37 s | lab testleri: 20 test sırayla 0,33 s; 4×0,4 s sırayla 1,80 s / paralel 0,46 s; tamamlama 12,5 ms |
| Aşama 6 | 0,166 s | 0,158 s | 0,39 s | koşullu bp (10⁶) 0,41 s; Debug by Expressions adımsız 0,027 s (Run 0,017 s); tamamlama 15,1 ms; ölçüm turu genel olarak ~%5 yavaş (makine yükü) |
