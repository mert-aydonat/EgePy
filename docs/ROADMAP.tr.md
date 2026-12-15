# EgePy Yol Haritası

*English: [ROADMAP.md](ROADMAP.md)*

Her sürümde neyin değiştiği: [CHANGELOG.tr.md](../CHANGELOG.tr.md) · v1.0'ın nasıl yapılıp test
edildiği, tüm ölçümleriyle: [DEVELOPMENT_LOG.tr.md](DEVELOPMENT_LOG.tr.md)

## Bilinen sorunlar (v1.1.0)

1. **Çok sayıda Debug oturumundan sonra editör daha fazla bellek kullanıyor.** Editörün web
   süreci Debug oturumu başına yaklaşık 130 KB büyüyor (1.000 oturumda yaklaşık 140 MB).
   EgePy'yi kapatıp açmak sıfırlar.
2. **Kilitli ekranda geçici yavaşlama.** Kilitli ekranda yapılan testlerde program çıktısı bir
   kez bir süre yavaşladı; tekrarlanamadı. Şüphelenilen sebep: macOS App Nap / zamanlayıcı kısma.
3. **Sembolik bağlantı üzerinden açılan dosya kaydedilince düz dosyaya dönüşüyor** (v1.0'dan
   beri). Bağlantının yerine kaydedilen metni içeren bir dosya konuyor; bağlantının gösterdiği
   dosya değişmeden kalıyor.
4. **Dış değişiklikle yeniden yüklenen dosyada breakpoint'ler aynı satır numarasında kalıyor.**
   Bir breakpoint'in üstüne satır eklendiyse veya oradan satır silindiyse artık başka bir satırı
   işaretliyor.
5. **Açıklanamayan açık dosya sınırı ölçümü.** EgePy açılışta açık dosya sınırını 4096'ya
   yükseltiyor; aynı test çalıştırmasının ilerleyen anında sınır 6400 ölçüldü. Sebebi bulunamadı.
   Etkisi yok: EgePy'nin çalıştırdığı programlar EgePy'nin başlatıldığı sınırı görüyor (örneğin
   256).

1–2 için ayrıntılar: [geliştirme günlüğü, "Bilinen sorunlar (v1.0)"](DEVELOPMENT_LOG.tr.md#bilinen-sorunlar-v10).

## v1.1.0

- **Yapıldı:** bir sekmede açıkken başka bir programın değiştirdiği dosyalar yeniden yükleniyor;
  sekmede kaydedilmemiş değişiklik varsa EgePy önce soruyor. Save artık eski bir sekmeyi daha
  yeni bir dosyanın üzerine yazmıyor (yüksek öncelikli, 2026-12-15'te bulundu). Ayrıntılar:
  [CHANGELOG](../CHANGELOG.tr.md#110---2026-12-15).

## v1.2.0

- Editörün Debug oturumu başına bellek büyümesini düzeltmek (1. bilinen sorun).
- Watches panelindeki "Add expression" yer tutucusunun kesik görünmesini düzeltmek
  ("Add expressio…").

## İleride

- **C/C++ desteği:** Command Line Tools'taki Apple clang ve LLDB, aynı debugger arayüzüyle;
  kod zekâsı için clangd, bellek hataları için AddressSanitizer ve aynı lab testleri.
- **Windows sürümü:** macOS'a özgü kısımlar (sinyaller, süreç grupları, borular, yollar, satır
  sonları, WebView)
  [geliştirme günlüğünde](DEVELOPMENT_LOG.tr.md#b-windows-sürümü--bugünkü-macos-varsayımları-değiştirilmedi-yalnızca-liste)
  listeleniyor.

## Sürüm etiketleri

Sonraki sürümler [SemVer](https://semver.org/lang/tr/)'e uygun üç haneli etiketlerle yayımlanır
(`v1.1.0`). `v1.0` etiketi 1.0.0 sürümünü gösterir.

## v1.0 sonrası özellik dondurma

v1.0'dan sonra EgePy'ye yalnızca hata düzeltmeleri girer: yeni özellik yok. Her düzeltme tüm
test paketinden geçmelidir (`scripts/test_all.sh`, `--tsan` ile de). "İleride" başlığındaki
maddeler ayrı bir sürüm kararı gerektirir.
