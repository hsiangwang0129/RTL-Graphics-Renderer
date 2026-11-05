# 原始模型 TXT 驗證結果

2026-10-20（Asia/Taipei）。目前 RTL 從原始輸入跑到 finish，**4/4 PASS**，沒有修改 RTL 或既有繳交包。

## 模型檔的身分

附件 README 只說明 `*_v.txt` 為頂點、`*_e.txt` 為 index，沒有獨立的矩陣、影像尺寸或 golden。

- `teapot_v.txt`：696 個 XYZ 頂點；`teapot_e.txt`：880 個三角形。
- `hutao_v.txt`：25,484 個 XYZ 頂點；`hutao_e.txt`：32,110 個三角形。
- 將頂點逐一轉成 FP32、index 轉成整數後，teapot 的全部輸入 words 與公開 p1 完全相同；hutao 的全部輸入 words 與公開 p2、p3、p4 完全相同。
- 因此這次使用公開場景的矩陣、影像尺寸與 Frame golden；p2–p4 用同一組 hutao 幾何資料、不同 view matrices。它們不是另外取得的 hidden golden。

## 實測

| Pattern | 模型 | 頂點 | 三角形 | Cycles | 掃描候選 pixel | 結果 |
|---|---|---:|---:|---:|---:|---|
| p1 | teapot | 696 | 880 | 51,478 | 32,933 | PASS |
| p2 | hutao | 25,484 | 32,110 | 873,029 | 195,152 | PASS |
| p3 | hutao | 25,484 | 32,110 | 845,078 | 167,201 | PASS |
| p4 | hutao | 25,484 | 32,110 | 851,977 | 174,100 | PASS |

每個場景都比對完整 65,536 個 Frame words，mismatch 為 0。上述 cycles 與先前 screen cache 版本紀錄相同；TB 的 cycle 計數口徑排除初始化及矩陣傳輸。

詳細檢查包含全部頂點轉換、Vertex SRAM 寫回、Index／座標讀取、bbox 掃描、pixel 中心與 coverage、Frame 寫入、cache 存取、最後寫入完成後的 finish，以及最終 Frame golden。模擬輸入是從本次提供的 TXT 重新轉出的檔案，不是修改 RTL 來辨識模型。

## 驗證環境與界線

- Icarus Verilog + 本專案自寫 DW 行為替身 + C FP32/VPI，使用現有詳細測試平台。
- 這次沒有使用課程 VCS / Synopsys DW，不等於正式工具結果；也沒有執行或宣稱通過新的 hidden patterns。
- 目前五個繳交核心檔案與先前封裝時的雜湊完全一致。
- Log 會有兩則 `$readmemh` 載入檔案短於 1M-word SRAM 宣告範圍的警告。輸入檔長度與實際頂點／index 數量一致，已載入的有效範圍由詳細 checker 檢查；這不是 Frame mismatch。

## 重跑

在專案根目錄：

```sh
cd 1151_hw2/02_verify
python3 models_bench.py --backend local --build build/models_from_txt_v1
```

在具備課程 VCS / DW 的 Linux server，保持 `hw2_models/`、`1151_hw2/00_testdata/`、`01_rtl/`、`02_verify/` 相對位置：

```sh
python3 models_bench.py --backend vcs --build build/models_from_txt_vcs
```

此工具不加入繳交檔案。編譯及模擬輸出在獨立 build 目錄，沒有覆寫原始模型、RTL 或公開測資。

## 證據

- [機器可讀結果、輸入與 RTL SHA-256](build/models_from_txt_v1/results.json)
- [p1 log](build/models_from_txt_v1/p1.log)
- [p2 log](build/models_from_txt_v1/p2.log)
- [p3 log](build/models_from_txt_v1/p3.log)
- [p4 log](build/models_from_txt_v1/p4.log)
- [可重跑腳本](models_bench.py)
