**目前進度：所有頂點轉換、所有三角形的 bbox 掃描、pixel 中心、coverage、Frame SRAM 寫入與 `finish` 已串接完成。** 每個三角形走 `BBOX_CAPTURE → PIXEL_INIT → PIXEL_SCAN → NEXT_TRIANGLE`；bbox 在畫面外時由 `PIXEL_INIT` 直接進入 `NEXT_TRIANGLE`。該 state 完成最後一筆寫入，再讀下一個三角形；最後一個則進入 `HOLD` 並拉高 `finish`。

我建議依序完成：

1. **補 bbox 的正式測試**  
   現有 `+CHECK_VERTICES` 尚未檢查 bbox。補上 FP32 邊界、整數起訖與 `bbox_outside` 的比對，再到 ADFP 驗證實際 DW 模型。

2. **建立 pixel 掃描器——已實作**  
   新增整數暫存器 `pixel_x`、`pixel_y`，從 bbox 左上角開始：
   - x 尚未到終點：x 加 1。
   - x 到終點：x 回到起點，y 加 1。
   - x、y 都到終點：完成掃描。
   - `bbox_outside == 1`：略過掃描。

   例如 x 範圍 2～4、y 範圍 3～4，順序應為：

   ```text
   (2,3) → (3,3) → (4,3) → (2,4) → (3,4) → (4,4)
   ```

   每拍走過一個候選 pixel，換列不增加額外 state。`+CHECK_VERTICES` 已補上順序、總數、outside 略過與終點檢查；正式 DW 模型仍需在 ADFP 驗證。

3. **產生 pixel 中心座標——已實作**  
   `pixel_x/y` 各經一個 `DW_fp_i2flt` 轉成 `pixel_x/y_fp`，再經 `DW_fp_add` 加上 `FP_HALF`，得到 `pixel_center_x/y`。例如 pixel `(2,3)` 使用取樣點 `(2.5,3.5)`。

   這是組合路徑，供 `PIXEL_SCAN` 的當前候選 pixel 使用，不增加 state 或掃描拍數。`+CHECK_VERTICES` 會在每個掃描邊緣比對整數轉浮點與中心座標；正式 DW 模型仍需在 ADFP 驗證。

4. **加入 coverage 判斷——已實作**  
   新增 `fp_edge.v`，用 FP32 計算有向兩倍面積：

   ```text
   E(a,b,p) = (bx-ax)*(py-ay) - (by-ay)*(px-ax)
   ```

   `tri_area2 = E(i,j,k)` 決定繞向，三條邊平行計算 `E(i,j,p)`、`E(j,k,p)`、`E(k,i,p)`。主面積為正時要求三者全 `>= 0`；為負時全 `<= 0`；主面積為零時不覆蓋。使用兩倍面積可省去除以二，判斷仍使用相同符號條件。

   `pixel_covered` 是 `PIXEL_SCAN` 當前 pixel 的組合結果，其他 state 或 outside bbox 時為 0。沒有新增掃描 state 或拍數；尚未驗證實際合成時序。已更新 `rtl.f`、`lint.tcl` 與逐 pixel 的參考檢查，正式 DW 模型與 golden 仍需在 ADFP 驗證。

5. **接上 Frame SRAM 寫入——已實作**  
   `PIXEL_SCAN` 中只有 `pixel_covered == 1` 才送出 `wef=1`、`wdataf=32'h000080FF`，地址用 `{4'd0, pixel_y, pixel_x}` 表示固定 stride 的 `256*y+x`。未 covered 時由每拍預設值讓 `wef=0`，保留 SRAM 既有內容。

   SRAM 輸出是上升緣更新的暫存器，記憶體會在下一個上升緣消耗它們。掃描最後一個 pixel 時仍正常送出寫入，離開 `NEXT_TRIANGLE` 的上升緣真正完成最後一筆；每個候選 pixel 仍只用一拍。

   `+CHECK_VERTICES` 逐拍檢查實際寫入的 enable、地址、顏色、順序及總數，並在 `finish` 後檢查全部 65,536 個 Frame pixel，同時比對獨立預期影像與作業 golden。

6. **擴展到所有三角形與 `finish`——已實作**  
   `triangle_idx` 從 0 到 `ntriangle-1`，`triangle_base` 從 0 開始每個三角形加 3。Index SRAM 的 i/j/k 改讀 `triangle_base`、`triangle_base+1`、`triangle_base+2`；每次 `READ_K_CAPTURE` 重設六個座標的讀取計數。

   `NEXT_TRIANGLE` 同時提供最後一筆 Frame 寫入完成的上升緣；還有三角形就更新 index/base 並回到 `READ_I_ADDR`，否則進入 `HOLD`。`finish <= (next_state == HOLD)` 是時脈觸發的暫存器更新，進入終止狀態時才拉高並保持，所有寫入埠回到 idle。零個三角形時仍轉換所有頂點；空頂點輸入直接完成。

   本機以 C FP32 算術作為 DW 行為替身，跑完整矩陣輸入、所有頂點與所有三角形後，public p1-p4 的全部 65,536 個 Frame pixel 都與 golden 一致。cycles 分別為 71,166、1,591,681、1,563,730、1,570,629（從矩陣送完後開始計數）。另通過 9 組完整流程測試，包括 65,535 個三角形、空輸入、零三角形、零尺寸、雙繞向、重疊、退化、畫面外與最大 viewport。這些結果不代表已驗證實際 Synopsys 模型、hidden、SpyGlass 或合成時序。

**下一步是到 ADFP 跑實際 DW 模型的 p1-p4 與 SpyGlass，確認正式工具結果。** bbox 的獨立正式檢查仍可補強；在 correctness 確認後，再根據 cycle 分布規劃效能調整。
