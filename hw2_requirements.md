# HW2 規格與助教答覆對照

核對日期：2026-10-19（Asia/Taipei）。PDF 全部 6 頁已於先前核對；本次讀取最新討論快照並逐項比對原快照，最新共 1,321 行，包含 10/19 19:23 前的可見助教答覆。

## 來源與優先順序

- [作業 PDF](1151_hw2_v1.pdf)，SHA-256：`ddf18dd91cf8dc309c7f003ffb132628e84e187f947218cdbbead0c01bed8361`。
- [最新討論快照](</Users/shawn/.codex/attachments/8602b7c2-372b-4d0b-bb51-49dade203e33/Pasted text.txt>)，SHA-256：`208a776ef0a370cf30b938b374e998adf184fc3eb226b933012c17d573965f09`。這是提供的靜態快照，不代表後續沒有新增答覆。
- [先前討論快照](</Users/shawn/.codex/attachments/17e62dcb-6d75-4747-a2fe-79ebd54fe148/Pasted text.txt>)，SHA-256：`097d9593465ebb84b91624361369d78b561a91cda469ee5bf0df84e42b8a5bd5`，保留供歷史對照。
- 使用者指定：PDF 與討論中的**助教答覆**是本專案的最高作業依據，優先於先前對話、既有 RTL、自訂 TB 與筆記。
- 助教明確補充或修正之處，依該答覆解讀；未解決的衝突明列，不自行補成規定。同學提問、假設與範例不等於助教核准。
- 本文件是摘要；有疑義時回到原文。

## PDF：介面、功能與最終驗證

| 項目 | 規定 | 出處 |
|---|---|---|
| Top / reset | `core`；`rstn` 是低有效非同步 reset | p.2 |
| 時序 | 輸入於 falling edge 同步；輸出於 rising edge 同步 | p.2 |
| 固定輸入 | width/height 各 8 bit，nvertex/ntriangle 各 16 bit；模擬期間固定 | p.2 |
| matrix | valid 高時有效；先 16 筆 Mv，再 16 筆 Mp，皆 row-major | p.2、p.4 |
| finish | 表示 rendering 完成，TB 在其為高時檢查 Frame Memory | p.2 |
| Memory | 三組各 1,048,576 x 32 bit，地址 20 bit，we=0 讀、we=1 寫，遵守讀寫波形 | p.2、p.4 |
| Vertex 輸入 | 頂點 i 的 x/y/z 位於 `3*i / 3*i+1 / 3*i+2` | p.4 |
| Index 輸入 | 三角形 l 的 i/j/k 位於 `3*l / 3*l+1 / 3*l+2` | p.4 |
| Frame | pixel `(x,y)` 位於 `256*y+x`；stride 固定 256，不是 width | p.4 |
| Pixel 值 | covered=`32'h000080FF`；uncovered=`32'hFFFFFFFF` | p.5 |

PDF p.2-p.3：所有頂點完成 Steps 1-5：建立 `(x,y,z,1)`、使用 view/projection matrices、`q'=Mp*Mv*q`、perspective divide 得到 `(x/w,y/w,z/w)`，再轉螢幕座標：

```text
screen_x = (ndc_x + 1) * 0.5 * width
screen_y = (1 - ndc_y) * 0.5 * height
```

PDF p.3-p.4：所有三角形進行 Step 6 coverage test，像素取樣點是中心 `(x+0.5,y+0.5)`。若主三角形有向面積 >0，三個子三角形面積須全 >=0；若主面積 <0，三個子面積須全 <=0。兩種繞向都支援，零面積不符合任一條件。

## 所有已回答問題的對照

| 題號 | 助教答覆及適用界線 |
|---|---|
| 開頭 Reminders | 不確定可合成性的訊息應提問；所有自寫 RTL 加入 lint.tcl 的 read_file；討論區禁止貼自己的程式文字/程式截圖，違反扣 10 分。 |
| Q1、Q2 | rdataf 未讀取的 W240 可豁免；hidden 也會由 TB 初始化 Frame Memory 為 uncovered。不能推廣為所有未使用輸入都可豁免。 |
| Q3 | 無 warning/error 時，助教認為可合成；須併讀 Q46/Q47，不能反推要求零訊息。題號不應重複。 |
| Q4、Q28 | 三組記憶體的空餘空間都可暫存中間資料；仍須保存需要的輸入與正確最終結果。 |
| Q5 | Grading 會提供 test.v、memory.v，不需繳交自己的 TB / memory 模型。 |
| Q6 | 所述超過 4096-bit 限制的 SpyGlass error 可豁免。 |
| Q7、Q8 | DW 當作 Verilog module 使用；library 位於 `/usr/cad/synopsys/synthesis/cur/dw/sim_ver`；助教說 IP 存在 server，不可下載。 |
| Q9 | 不需 near/far-plane clipping；頂點都在 near/far planes 間。這不代表 screen x/y 一定在畫面內。 |
| Q10 | 可在 rtl.f 用 `-y <DesignWare library path>`。 |
| Q11 | Reference 中間資料用 FP32，運算順序由 compiler 決定。提到解析度低、邊界不特殊處理，沒有訂出容許幾個錯誤 pixel 的規則；併讀 Q29/Q35。 |
| Q12 | Grading 同樣採 **100,000,000 cycles** 上限；需要更多 cycles 時應回報。 |
| Q13 | 沒有額外座標大小限制；畫面外三角形也需正確判斷，不能假設投影座標全在 viewport 內。 |
| Q14-Q17、後續追問、Q21 | 第一次 valid 高後才開始所有動作，包括 Vertex/Index 預讀。一次 simulation 一個 pattern、一次 valid 傳輸區間、一次 reset；不是只輸入一筆 matrix。 |
| Q18 | 大陣列 W123、超過 mthresh 的 SYN_5273，以及由此引起的不可合成報告可豁免；不等於任意不可合成 RTL 可豁免。 |
| Q19 | DW 缺定義造成的 black-box error 可豁免，不適用遺漏的自寫子模組。 |
| Q20 | 最大影像 255x255，小於 Frame 256x256；未使用區域維持 uncovered。有效範圍 `0<=x<width`、`0<=y<height`，第 255 欄/列不在最大影像內。 |
| Q22 | 可用 `set_option y {library path}`、`set_option libext {.v}`、`set_option ignorelibs yes`。 |
| Q23 | 所有 DW 模組可用，包括 divider。 |
| Q24 | 允許 SPYGLASS_DC_PATH、dw yes、mthresh 4096 的設定；是允許，不是要求所有設計全加。 |
| Q25 | Performance 使用 p1-p7 cycles 總和，不只最後一個 pattern。 |
| Q26（兩則同號） | 只限制 cycles，沒有額外模擬/SpyGlass 執行秒數上限；約 200 秒 CPU time 的例子可接受。 |
| Q27 | for 展開超過 2048 次的 SYNTH_5230 可豁免，不等於任意動態迴圈可合成。 |
| Q29 | Reference 中間資料 FP32；不指定特定順序/rounding；**仍逐像素比對 golden**。若發現 rounding 差異，需回報，沒有自動容錯保證。 |
| Q30 | 真正不可合成的 warning 不可豁免，扣除 10% 且影響 performance ranking 層級；DW warning 可豁免。不能只看訊息標籤或數量。 |
| Q31 | DW_fp_mult 接 FP32 常數的 checkPinToSupply 可豁免。 |
| Q32 | DW_fp_div / DW_fp_i2flt 的命名衝突 ELAB_3519 可豁免，工具可能有 bug。 |
| Q33 | DW status 等輸出接到 wrapper unused wire 的 set-but-not-read W528 可豁免，即使訊息位置在自寫 wrapper。 |
| Q34 | Reference 先算 Mv*q 再算 Mp*q1；先合併矩陣的方式也表示可以。Reference 為 IEEE-754 single precision，助教認為 compiler 預設 rounding 應為 nearest even；不是新增強制 rounding 規則。 |
| Q35 | **FP32 是 reference 的實作方式，不是學生 RTL 唯一可用格式。** 不論實作方式比對 golden；仍需可合成並符合功能/協定，不能保證任意 fixed-point/高精度實作都會得到相同 pixel。 |
| Q36 | 所有 patterns 包含 hidden 的 FoV v=0.25*pi、near n=0.1、far f=100 固定；可推導相應 Mp 元素，不必等對應輸入抵達。不是說 Mv 固定或任意矩陣元素可硬編碼。 |
| Q37 | 所述 mthresh 相關錯誤可豁免；**不用繳交 lint.tcl**。不必為清報告無限調高門檻。 |
| Q38 | DW 未連接/未使用輸出都可豁免，包括 status 的 W287b；不用加入假運算。 |
| Q39 | 邊界 inclusive，採 >=0 / <=0；**零面積三角形不覆蓋任何 pixel**。 |
| Q40 | 可拆多個 RTL 檔；仍需在 lint read_file 和 VCS rtl.f 列完整。 |
| Q41 | 在提問所述條件下可反向處理三角形：每個仍處理、內部 i/j/k 順序保留、結果一致，finish 前完成寫入。 |
| Q42 | 明確確認所有 patterns 的 perspective-divide **w!=0**。提問也問 finite/NaN/Inf，但答覆只具體說 w，不能編造所有特殊數值的處理規則。 |
| Q43 | 可自由排程，按需求轉換頂點，不必先全部轉換再畫；PDF 要求所有頂點完成 Steps 1-5 仍在。 |
| Q44 | 所需矩陣已能自行算出時，可在其餘 matrix 仍輸入期間開始後續步驟；併讀 Q21，不代表 valid 前可預讀/運算。 |
| Q45 | lint_rtl_enhanced.spq 的 W339 overload specification 被忽略 warning 可豁免。 |
| Q46、Q47 | 核心要求是可合成，某些特殊不可合成語法不可豁免；不是 warning/error 一律歸零，也未規定所有 FSM 必須拆成固定段數。 |
| Q48（新增答覆） | 不需繳交修改後的 lint.tcl，與 Q37 一致。 |
| Q49（新增答覆） | 頂點／三角形數量在記憶體地址範圍內；實際介面仍為 16-bit nvertex/ntriangle，不依 public 數量縮小支援範圍。 |
| Q50（新增答覆） | 提問所述保留較高中間精度的方法可選用；reference 仍用 FP32。發現 rounding 引起 pixel 差異應回報，沒有新增自動容錯保證。 |
| Q51（陳威佑，新增答覆） | 提供的方法是 baseline，可自行設計演算法並省略計算。答覆針對提問中可證明結果不變的情境；不能依辨識 pattern 或已知 golden 硬編答案。此次 LRU 仍逐一處理所有三角形。 |
| Q51（蕭以勝，新增答覆） | DesignWare 模組內的 warning 可豁免。 |
| Q52（新增） | 可針對指定的 W123 大訊號與 W528 未使用 DW status 輸出，加入局部 inline waiver；不是允許停用所有檢查。 |
| Q53（新增） | SpyGlass report 只需放入 ADFP 提交檔案，與既有 COOL 版可省略 report 的說明一致。 |

## 評分、繳交與來源差異

- PDF p.5：SpyGlass 10%（lint_rtl、lint_rtl_enhanced），public p1-p4 共 40%，hidden p5-p7 共 30%，performance 20%。先比 correctness，同層再比 cycles。不得把測資答案直接寫進 RTL。
- 正式 grading command（PDF p.5）：

  ```sh
  vcs -f rtl.f +PATTERN=p1 -full64 -R -debug_access+all +v2k -sverilog
  ```

  `+CHECK_VERTICES` 是本專案自訂的階段驗證，不會取代正式 TB 的 finish 與整張 Frame golden 比對。
- PDF p.1、p.6：截止 **2026-10-20（二）13:59**，不接受遲交，命名錯誤扣 5 分，不得抄襲。
- PDF p.5：目錄 `studentID_hw2/` 下有 `sg_violations.rpt` 和 `01_rtl/`；後者包含 rtl.f、core.v、其他自寫 RTL。學號字母小寫，在 Linux server 打包，置於 ADFP home 並提交 COOL；COOL 版可省略 sg report。Q5/Q37 確認不需 test.v、memory.v、lint.tcl。
- **命名更新/差異**：PDF 寫 `studentID_hw2_vk.tar`、`tar -cvf`；討論開頭 Reminders 寫 `cvsd_hw2_vk.tar.gz` 並要求參閱公告。附件未提供公告全文，不能自行猜完整前綴，也不能再以 PDF 的 `.tar` 為唯一現行規則；正式打包前要核對公告。

## 最新快照的更新範圍

原快照未答的 Q48～兩則 Q51 均已新增答覆，另有 Q52、Q53。最新答覆不會讓自訂 reference 成為官方 golden，也不取消可合成、介面時序及最後寫入完成後才 finish 的要求。

## 本專案的實作選擇與驗證界線

- Vertex SRAM 寫回 screen x/y、保留原 z 是內部儲存策略，不是規定的最終輸出；最後須正確產生 Frame Memory。
- READ_TRI_ADDR/WAIT/CAPTURE、tri_coord_count、FSM 段數、DW 元件顆數、bounding-box 掃描都是實作選擇，不是指定架構。
- NDC 的 [-1,1] 是可視範圍，不是所有頂點的保證範圍；不能先 clamp 畫面外頂點而改變三角形。
- 階段 PASS 不等於全部三角形、finish、整張畫面、hidden、新一版 lint 已通過。
- 教學依使用者偏好一步一步引導；沒有要求時，不直接貼整階段完整程式碼。
