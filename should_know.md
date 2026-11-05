## 作業依據（2026-10-19 核對）

後續實作與驗證以作業 PDF 及討論中**助教答覆**為最高作業依據。完整來源與逐題澄清整理在 [hw2_requirements.md](hw2_requirements.md)；同學未獲回答的問題、既有對話與自訂 TB 都不能取代規格。

特別注意：Q35 已澄清 FP32 是 reference 的實作方式，不是學生唯一可用格式；最終仍逐像素比對 golden。Q39 確認邊界點 covered、零面積三角形不覆蓋任何像素。Q21 禁止 valid 以前預讀；Q43/Q44 允許 valid 之後自由排程，並在所需矩陣備妥時提早開始運算。

最新 10/19 討論：Q50 允許提問所述較高中間精度方法；Q51 允許自行設計演算法並省略計算；Q52 允許指定大訊號／未使用 DW status 的局部 waiver。這些答覆不取消可合成、正確 Frame 與寫入完成後才 finish 的要求，詳見需求對照。

下列內容是目前實作的學習筆記；暫存器安排、SRAM 中間資料配置及元件拆分方式不代表作業強制要求。

## Stage 5：NDC -> 螢幕座標

### 公式

```
screen_x = (ndc_x + 1) × 0.5 × width
screen_y = (1 - ndc_y) × 0.5 × height
```

### 實際流程

目前實作將公式拆成下列子步驟，使用對應的 DW 元件完成。這是我們選擇的資料路徑；作業沒有強制拆成這些元件或限定元件顆數。

**步驟 1：把 `width`／`height` 從整數轉成浮點數**

`width`／`height` 這兩個 port 是 8-bit 整數，但後面要跟浮點數相乘，所以要先用 `DW_fp_i2flt` 轉型別。

| 表示方式 | 位元內容 |
|---|---|
| 整數 160，補成 32-bit | `32'h000000A0` |
| FP32 的 160.0 | `32'h43200000` |

```verilog
    DW_fp_i2flt #(
        .sig_width(23),
        .exp_width(8),
        .isize(32),
        .isign(0)
    ) u_width_to_fp (
        .a({24'd0, width}),
        .rnd(3'b000),
        .z(width_fp),
        .status(width_fp_status)
    );
```

**步驟 2：算出 offset，把 NDC 範圍從 [-1, 1] 平移到 [0, 2]**

```
x_offset = ndc_x + 1
y_offset = 1 - ndc_y     // y 軸方向相反，所以用減法
```

```verilog
    DW_fp_add #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_x_offset (
        .a(ndc_x),
        .b(FP_ONE),
        .rnd(3'b000),
        .z(x_offset),
        .status(x_offset_status)
    );
```

**步驟 3：乘上 0.5，把 [0, 2] 壓縮回 [0, 1]**

```
x_half = x_offset × 0.5
y_half = y_offset × 0.5
```

```verilog
    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_x_half (
        .a(x_offset),
        .b(FP_HALF),
        .rnd(3'b000),
        .z(x_half),
        .status(x_half_status)
    );
```

**步驟 4：乘上 `width`／`height`，得到最終的 pixel 座標**

```
screen_x = x_half × width_fp
screen_y = y_half × height_fp
```

```verilog
    DW_fp_mult #(
        .sig_width(23),
        .exp_width(8),
        .ieee_compliance(0)
    ) u_screen_x (
        .a(x_half),
        .b(width_fp),
        .rnd(3'b000),
        .z(screen_x_result),
        .status(screen_x_status)
    );
```

## 處理所有 vertex

| 暫存器 | 用途 | 變化 |
|---|---|---|
| `vertex_idx` | 判斷處理到第幾個頂點 | 每次加 1 |
| `vertex_base` | 決定該頂點的記憶體起點 | 每次加 3 |
