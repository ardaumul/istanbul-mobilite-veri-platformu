-- Oturum 6 | Ödev: bir hafta önceyle karşılaştırma
-- Bu dosyayı siz dolduruyorsunuz. Çalıştırma, terminalde depo kökünden:
--   bash oturumlar/06/spark.sh -f spark/kopru_haftalik.sql
-- Dosya kendi başına çalışır: ikinci kez çalıştığında aynı tabloyu verir.

-- Adım 1. lake.gold.kopru_haftalik tablosu
-- Kaynak: lake.gold.kopru_saatlik. Her köprü, gün ve saat için bir satır. Kolonlar:
--   kopru, tarih, saat, ort_arac  kaynak tablodaki gibi
--   gecen_hafta                   aynı köprüde, 7 gün önce, aynı saatteki ort_arac
--   fark                          ort_arac - gecen_hafta, bir ondalıkla
-- 7 gün önceki satırı olmayan satırlar tabloya girmez.

CREATE OR REPLACE TABLE lake.gold.kopru_haftalik
USING iceberg
AS
SELECT b.kopru,
       b.tarih,
       b.saat,
       b.ort_arac,
       g.ort_arac                      AS gecen_hafta,
       round(b.ort_arac - g.ort_arac, 1) AS fark
FROM lake.gold.kopru_saatlik b
JOIN lake.gold.kopru_saatlik g
  ON g.kopru = b.kopru
 AND g.saat = b.saat
 AND g.tarih = date_sub(b.tarih, 7);

-- Kontrol: 37226 satır beklenir.
SELECT count(*) AS satir, count(DISTINCT kopru) AS kopru, min(tarih) AS ilk_gun, max(tarih) AS son_gun
FROM lake.gold.kopru_haftalik;

-- Performans notu için: join'in planı ve tablonun dosyaları.
EXPLAIN
SELECT b.kopru, b.tarih, b.saat, b.ort_arac, g.ort_arac AS gecen_hafta, round(b.ort_arac - g.ort_arac, 1) AS fark
FROM lake.gold.kopru_saatlik b
JOIN lake.gold.kopru_saatlik g
  ON g.kopru = b.kopru AND g.saat = b.saat AND g.tarih = date_sub(b.tarih, 7);

SELECT count(*) AS dosya, round(avg(file_size_in_bytes) / 1024, 1) AS ort_kb
FROM lake.gold.kopru_haftalik.files;
-- Adım 2. Bakım ekibinin sorusu: gece 03.00'te trafiği haftadan haftaya en çok oynayan köprü
-- Her köprü için saat 3 satırlarında fark'ın mutlak değerinin ortalaması (abs), büyükten küçüğe.

SELECT kopru,
       round(avg(abs(fark)), 1) AS ort_mutlak_fark,
       round(avg(ort_arac), 1)  AS ort_arac
FROM lake.gold.kopru_haftalik
WHERE saat = 3
GROUP BY kopru
ORDER BY ort_mutlak_fark DESC;
-- Performans notu. Her sorunun altındaki Cevap satırını doldurun; satırlar -- ile başlar.
-- 1. Spark Adım 1'deki join için hangi stratejiyi seçti? Planın hangi satırında gördünüz, neden bu stratejiyi seçti?
-- Cevap: Broadcast join. EXPLAIN çıktısında BroadcastHashJoin satırı ve onun altında BroadcastExchange var.
-- Join'in iki tarafı da kopru_saatlik tablosu ve tablo küçük (40083 satır, 1 MB'ın altında). Bu boyut
-- spark.sql.autoBroadcastJoinThreshold eşiğinin (10 MB) altında kaldığı için Spark bir tarafın kopyasını
-- her göreve gönderdi; shuffle ve sıralama gerekmedi, sort-merge join'e göre daha ucuz.
-- 2. lake.gold.kopru_haftalik kaç dosyadan oluşuyor? Bu tabloya partition ekler miydiniz? Neden?
-- Cevap: .files sorgusu tablonun 1 dosyadan oluştuğunu gösteriyor. Partition eklemezdim: tablo 37 bin satır ve
-- birkaç yüz KB. Tarihe göre partition her gün için ayrı klasör ve dosya açar, 365 küçük dosya olur; Uygulama
-- 4'teki gibi dosya açma maliyeti okumayı yavaşlatır. Partition ancak her parçada yüzlerce MB veri olduğunda kazandırır.
-- 3. Adım 2'nin sonucuna göre bakım ekibi geçen haftanın gece trafiğine hangi köprüde en az güvenebilir?
-- Cevap: Yavuz Sultan Selim Köprüsü. Saat 03.00'te araç ortalaması bir haftadan ötekine ortalama 13,1 araç
-- oynuyor; bu, ikinci sıradaki Haliç Köprüsü'nün (7,2) yaklaşık iki katı. Gece trafiği en yüksek köprü de o
-- (ortalama 68 araç), ama oransal olarak da en çok oynayan köprü; geçen haftaya bakarak plan yapmak burada en riskli.
