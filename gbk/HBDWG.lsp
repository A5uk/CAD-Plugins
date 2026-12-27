;;; HBDWG.lsp  v12
;;; Commands / 命令:
;;;   HBDWG   合并文件夹 (可选含子文件夹) 中的所有 DWG, 统一标注样式, 标注字高跟随各自折弯注释(无折弯平板自动跟随材质行),
;;;           精确识别各自不同大小的图框并固定底部对齐到同一水平线, 在图框下方统一顶端对齐复制
;;;           纯净的 1:1 激光切割白线展开图 (自动剥离虚线折弯线与圆孔中心十字标记, 并分入 HB_FLAT_CUT / HB_FLAT_TXT 图层),
;;;           在不打印图层标出图框与异常提醒, 并导出精确 1:1 轮廓尺寸 BOM
;;;   HBPP    手动匹配单张图的标注字高 (保护并还原原图环境变量与图层锁定状态)
;;;   HBFLAT  手动提取某张图的展开图并居中放到图框下方 (可选仅白线+材质行, 自动识别比例还原 1:1 并过滤折弯虚线/圆心十字)
;;;
;;; v12 重点升级 (与 SolidWorks 钣金自动出图插件 v3.7 双端协同打通):
;;;   1. 图框下方 1:1 激光展开图纯净度升级: 复制白线时新增有效连续线型校验 (同时解析实体与图层线型, 彻底过滤白色
;;;      CENTER/DASHED/PHANTOM 虚线折弯线) + 圆孔中心 "+" 十字中心符号线几何过滤 (消除激光软件多余穿孔点); 上方工程图原样保留。
;;;   2. 激光切割与文字自动分图层: 图框下方 1:1 切割轮廓默认归入 HB_FLAT_CUT 图层 (白色连续线), 材质/厚度/数量文字归入
;;;      HB_FLAT_TXT 图层 (绿色), 既支持框选一拉导出 DXF, 也支持 CypCut 按图层一键只导切割线。
;;;   3. 多行材质注释兼容 + 无文字 2 视图平板兜底 + BOM 实测 1:1 净轮廓尺寸: 支持首行带零件名的双行材质注释解析;
;;;      即使未加材质行也能识别 2 视图激光平板; HBDWG_BOM.csv 直接读取 1:1 净切割轮廓外框, 消除中心线外伸误差。
;;;
;;; v11 重点升级 (适配无折弯平面件精简 2 视图 & 独立放大剖视图防串扰):
;;;   1. 无折弯平面件字高精准同步 & 消除误报警告: 当图纸无折弯注释但存在"材质/厚度/数量"行时, 标注字高
;;;      自动优先跟随材质行字高 (避免被标题栏小表头文字拉小), 且识别为正常激光平板件不再误报 HB_WARN 异常框。
;;;   2. 1:1 比例因子双层采样防串扰: 优先取紧贴展开图自身 (<=6% 跨度) 的尺寸 LinearScaleFactor,
;;;      无紧贴标注时再回退近邻圈, 彻底杜绝下方/右侧独立放大剖视图靠近展开图时带偏 1:1 还原倍率。
;;;   3. HBDWG_BOM.csv 板厚列自动清洗 "T=" 前缀 (如 "T=1.5mm" -> "1.5mm")。

(vl-load-com)

;; ==================== 用户可调设置 ====================
(setq *hb:flat-layers*     "0"                          ; 展开图白线所在图层, 多个用逗号隔开 (如 "0,轮廓"); nil = 不限图层
      *hb:flat-white-only* T                            ; T = 仅复制白色连续实线(自动排除品红线、白色虚线折弯线与圆孔中心十字线)
      *hb:flat-dest-layer* "HB_FLAT_CUT"                ; 复制出的 1:1 激光切割轮廓图层 (nil = 保持原图层)
      *hb:flat-txt-layer*  "HB_FLAT_TXT"                ; 复制出的展开图下方材质/文字图层 (nil = 跟随 *hb:flat-dest-layer*)
      *hb:label-pat*       "*/*MM/*,*MM*PCS*,*MM*件*"   ; "材质/厚度/数量" 文字格式 (如 SUS304/1.5mm/2PCS 或 盖板1.5mm2PCS)
      *hb:bend-keys*       "*上*,*下*,*折*,*UP*,*DOWN*" ; 折弯注释关键词 (逗号隔开, 可补充泰语或缩写)
      *hb:bend-ang*        "*°*,*%%D*,*\\U+00B0*,*度*"  ; 折弯角度特征
      *hb:font*            "Arial"                      ; 统一标注与文件名使用的字体
      *hb:draw-pdf-frame*  T                            ; T = 在不打印图层 HB_PDF_FRAME 上画出识别到的精确图框
      *hb:draw-warn*       T                            ; T = 在不打印图层 HB_WARN 上给异常图纸画洋红色视觉标记
      *hb:export-bom*      T)                           ; T = 合并完成后在源文件夹自动导出 HBDWG_BOM.csv

;; 切换样式时原样保留的属性 (尺寸数值、公差、前后缀、小数位)
(setq *hb:keep*
  '("LinearScaleFactor" "TextPrefix" "TextSuffix" "TextPrecision"
    "PrimaryUnitsPrecision" "SuppressTrailingZeros"
    "ToleranceDisplay" "ToleranceUpperLimit" "ToleranceLowerLimit"
    "TolerancePrecision" "ToleranceHeightScale"))

;; 需要保护/还原的标注系统变量
(setq *hb:dim-vars*
  '("DIMSCALE" "DIMLFAC" "DIMTXT" "DIMASZ" "DIMZIN"
    "DIMDSEP" "DIMTXSTY" "DIMTAD" "DIMTIH" "DIMTOH"))

;; 会话内记住上次运行的参数 (未设置时使用默认值)
(if (null *hb:opt-k*)       (setq *hb:opt-k*       1.0))
(if (null *hb:opt-per*)     (setq *hb:opt-per*     5))
(if (null *hb:opt-flat*)    (setq *hb:opt-flat*    "Mat"))
(if (null *hb:opt-scale*)   (setq *hb:opt-scale*   "Yes"))
(if (null *hb:opt-recurse*) (setq *hb:opt-recurse* "No"))

;; ==================== 基础工具函数 ====================
(defun hb:get (obj prop / r)
  (if (vlax-property-available-p obj prop)
    (progn
      (setq r (vl-catch-all-apply 'vlax-get-property (list obj prop)))
      (if (not (vl-catch-all-error-p r)) r))))

(defun hb:put (obj prop val)
  (if (and val (vlax-property-available-p obj prop T))
    (vl-catch-all-apply 'vlax-put-property (list obj prop val))))

(defun hb:setvar (name val)
  (if (and (getvar name) (not (null val)))
    (vl-catch-all-apply 'setvar (list name val))))

(defun hb:trim (s)
  (if s (vl-string-trim " \t\r\n" s) ""))

;; 去掉 .dwg 后缀 (保留子文件夹相对路径, 如 Sub\part1)
(defun hb:strip-ext (s / n)
  (setq n (strlen s))
  (if (and (> n 4) (= (strcase (substr s (- n 3))) ".DWG"))
    (substr s 1 (- n 4))
    s))

;; 稳定排序 (O(N log N) 且保留重复值)
(defun hb:sort-keep (_hb_lst _hb_fn / _hb_i _hb_t _hb_x)
  (setq _hb_i 0)
  (foreach _hb_x _hb_lst
    (setq _hb_t (cons (cons _hb_i _hb_x) _hb_t)
          _hb_i (1+ _hb_i)))
  (mapcar 'cdr
    (vl-sort _hb_t
      '(lambda (_hb_a _hb_b)
         (cond
           ((apply _hb_fn (list (cdr _hb_a) (cdr _hb_b))) T)
           ((apply _hb_fn (list (cdr _hb_b) (cdr _hb_a))) nil)
           (T (< (car _hb_a) (car _hb_b))))))))

;; 自然排序 (使 2.dwg 排在 10.dwg 之前)
(defun hb:digit-p (ch)
  (and (>= ch 48) (<= ch 57)))

(defun hb:nat-chunks (s / i n ch res cur)
  (setq s (strcase s) n (strlen s) i 1)
  (while (<= i n)
    (setq ch (ascii (substr s i 1)))
    (if (hb:digit-p ch)
      (progn
        (setq cur "")
        (while (and (<= i n) (hb:digit-p (ascii (substr s i 1))))
          (setq cur (strcat cur (substr s i 1)) i (1+ i)))
        (setq res (cons (cons T (list (vl-string-left-trim "0" cur) cur)) res)))
      (progn
        (setq cur "")
        (while (and (<= i n) (not (hb:digit-p (ascii (substr s i 1)))))
          (setq cur (strcat cur (substr s i 1)) i (1+ i)))
        (setq res (cons (cons nil cur) res)))))
  (reverse res))

(defun hb:nat-less (s1 s2 / c1 c2 a b res done d1 d2)
  (setq c1 (hb:nat-chunks s1) c2 (hb:nat-chunks s2))
  (while (and c1 c2 (not done))
    (setq a (car c1) b (car c2) c1 (cdr c1) c2 (cdr c2))
    (cond
      ((and (car a) (car b))
        (setq d1 (car (cdr a)) d2 (car (cdr b)))
        (cond
          ((/= (strlen d1) (strlen d2))
            (setq res (< (strlen d1) (strlen d2)) done T))
          ((/= d1 d2)
            (setq res (< d1 d2) done T))
          ((/= (cadr (cdr a)) (cadr (cdr b)))
            (setq res (< (strlen (cadr (cdr a))) (strlen (cadr (cdr b)))) done T))))
      ((and (not (car a)) (not (car b)))
        (if (/= (cdr a) (cdr b))
          (setq res (< (cdr a) (cdr b)) done T)))
      (T
        (setq res (if (car a) T nil) done T))))
  (if done res (< (length c1) (length c2))))

;; 列出目录 (可选含子目录) 下的所有 DWG 完整路径
(defun hb:list-dwgs (dir recurse / res f d)
  (foreach f (vl-directory-files dir "*.dwg" 1)
    (setq res (cons (strcat dir f) res)))
  (if recurse
    (foreach d (vl-directory-files dir nil -1)
      (if (not (member d '("." "..")))
        (setq res (append (hb:list-dwgs (strcat dir d "\\") T) res)))))
  res)

(defun hb:names (col / r o)
  (vlax-for o col (setq r (cons (strcase (vla-get-Name o)) r)))
  r)

;; 新带进来的图块/样式改成唯一名称, 避免后面的文件被同名定义覆盖
(defun hb:isolate (col old prefix / lst name o)
  (vlax-for o col (setq lst (cons o lst)))
  (foreach o lst
    (setq name (vla-get-Name o))
    (if (and (/= name "")
             (not (member (strcase name) old))
             (not (wcmatch (strcase name) "`**,_*,*|*,HB_*,BASE_*")))
      (vl-catch-all-apply 'vla-put-Name (list o (strcat prefix name))))))

(defun hb:unlock (doc / l)
  (vlax-for l (vla-get-Layers doc)
    (vl-catch-all-apply 'vla-put-Lock (list l :vlax-false))))

;; 保存与还原环境 (标注变量、当前标注样式、锁定图层)
(defun hb:save-env (doc / vars ds locked l)
  (setq vars (mapcar '(lambda (v) (cons v (getvar v))) *hb:dim-vars*)
        ds   (vl-catch-all-apply 'vla-get-ActiveDimStyle (list doc)))
  (if (vl-catch-all-error-p ds) (setq ds nil))
  (vlax-for l (vla-get-Layers doc)
    (if (= (vla-get-Lock l) :vlax-true)
      (setq locked (cons l locked))))
  (list vars ds locked))

(defun hb:restore-env (doc env / v l)
  (if env
    (progn
      (if (cadr env)
        (vl-catch-all-apply 'vla-put-ActiveDimStyle (list doc (cadr env))))
      (foreach v (car env) (hb:setvar (car v) (cdr v)))
      (foreach l (caddr env)
        (vl-catch-all-apply 'vla-put-Lock (list l :vlax-true))))))

(defun hb:ensure-layer (doc name col plottable / lay)
  (setq lay (vl-catch-all-apply 'vla-add (list (vla-get-Layers doc) name)))
  (if (not (vl-catch-all-error-p lay))
    (progn
      (if col (vl-catch-all-apply 'vla-put-Color (list lay col)))
      (if (not plottable)
        (vl-catch-all-apply 'vla-put-Plottable (list lay :vlax-false)))
      lay)))

(defun hb:make-style (doc / ts ds v)
  (setq ts (vla-add (vla-get-TextStyles doc) "HB_TXT"))
  (vl-catch-all-apply 'vla-SetFont (list ts *hb:font* :vlax-false :vlax-false 1 34))
  (hb:ensure-layer doc "HB_DIM" 3 T)
  (if *hb:flat-dest-layer* (hb:ensure-layer doc *hb:flat-dest-layer* 7 T))
  (if *hb:flat-txt-layer*  (hb:ensure-layer doc *hb:flat-txt-layer* 3 T))
  (if *hb:draw-pdf-frame*  (hb:ensure-layer doc "HB_PDF_FRAME" 8 nil))
  (if *hb:draw-warn*       (hb:ensure-layer doc "HB_WARN" 6 nil))
  (setq ds (vla-add (vla-get-DimStyles doc) "HB_DIM"))
  (foreach v (list (cons "DIMSCALE" 1.0) (cons "DIMLFAC" 1.0)
                   (cons "DIMTXT" 3.5) (cons "DIMASZ" 2.8)
                   (cons "DIMZIN" 8) (cons "DIMDSEP" ".")
                   (cons "DIMTXSTY" "HB_TXT") (cons "DIMTAD" 1)
                   (cons "DIMTIH" 0) (cons "DIMTOH" 0))
    (hb:setvar (car v) (cdr v)))
  (vla-CopyFrom ds doc)
  (vla-put-ActiveDimStyle doc ds))

;; 缓存图层状态: (大写图层名 是否可见 颜色号 大写线型名)
(defun hb:layer-info (doc / res l nm vis col lt)
  (vlax-for l (vla-get-Layers doc)
    (setq nm  (strcase (vla-get-Name l))
          vis (and (= (vla-get-LayerOn l) :vlax-true)
                   (= (vla-get-Freeze l) :vlax-false)
                   (/= nm "DEFPOINTS")
                   (not (wcmatch nm "HB_PDF_FRAME,HB_WARN")))
          col (hb:get l "Color")
          lt  (hb:get l "Linetype"))
    (setq res (cons (list nm vis col (if lt (strcase lt) "CONTINUOUS")) res)))
  res)

;; 判断对象是否属于"有效可见对象" (跳过关闭/冻结/Defpoints图层、隐藏对象、点、射线、空文字)
(defun hb:ent-vis-p (obj lay-map / lay info vis et s)
  (setq lay  (hb:get obj "Layer")
        info (if lay (assoc (strcase lay) lay-map))
        vis  (if info (cadr info) T))
  (if (and vis (/= (hb:get obj "Visible") :vlax-false))
    (progn
      (setq et (cdr (assoc 0 (entget (vlax-vla-object->ename obj)))))
      (cond
        ((member et '("POINT" "XLINE" "RAY" "VIEWPORT" "ATTDEF")) nil)
        ((member et '("TEXT" "MTEXT" "MULTILEADER"))
          (setq s (hb:plain (hb:get obj "TextString")))
          (/= s ""))
        (T T)))))

;; 获取对象有效颜色号 (ByLayer 256 -> 取所在图层颜色; ByBlock 0 -> 视作7)
(defun hb:eff-color (obj lay-map / col lay info)
  (setq col (hb:get obj "Color"))
  (cond
    ((or (null col) (= col 0)) 7)
    ((= col 256)
      (setq lay  (hb:get obj "Layer")
            info (if lay (assoc (strcase lay) lay-map)))
      (if (and info (numberp (caddr info))) (caddr info) 7))
    (T col)))

;; 获取对象有效线型名 (ByLayer/ByBlock -> 取所在图层线型; 默认 "CONTINUOUS")
(defun hb:eff-ltype (obj lay-map / lt lay info)
  (setq lt (hb:get obj "Linetype"))
  (setq lt (if lt (strcase lt) "CONTINUOUS"))
  (cond
    ((or (= lt "") (= lt "CONTINUOUS")) "CONTINUOUS")
    ((wcmatch lt "BYLAYER,BYBLOCK")
      (setq lay  (hb:get obj "Layer")
            info (if lay (assoc (strcase lay) lay-map)))
      (if (and info (cadddr info) (/= (cadddr info) ""))
        (cadddr info)
        "CONTINUOUS"))
    (T lt)))

;; 判断对象是否为连续实线 (排除 CENTER/DASHED/PHANTOM 等折弯线与中心线)
(defun hb:cont-p (obj lay-map)
  (= (hb:eff-ltype obj lay-map) "CONTINUOUS"))

;; 判断对象是否为白色 (颜色 7)
(defun hb:white-p (obj lay-map)
  (= (hb:eff-color obj lay-map) 7))

;; 判断对象是否为白色连续切割实线 (同时满足白色 + 连续线型)
(defun hb:white-cut-p (obj lay-map)
  (and (hb:white-p obj lay-map)
       (hb:cont-p obj lay-map)))

;; 判断对象是否为 2D 视图彩色/虚线特征 (折弯线、孔中心十字线等, 不会出现在 3D 轴测图)
(defun hb:bend-geo-p (obj lay-map)
  (or (/= (hb:eff-color obj lay-map) 7)
      (not (hb:cont-p obj lay-map))))

;; 强折弯线特征 (品红 color=6 或非连续线型, 用于无折弯注释且无材质行时的独立锚定, 避免误判装配图)
(defun hb:mag-bend-p (obj lay-map)
  (or (= (hb:eff-color obj lay-map) 6)
      (not (hb:cont-p obj lay-map))))

;; 提取对象列表中所有 CIRCLE 的 (cx cy r) 列表 (用于过滤圆孔/圆盘圆心 "+" 中心符号线)
(defun hb:collect-circles (objs / cirs o d)
  (foreach o objs
    (setq d (entget (vlax-vla-object->ename o)))
    (if (= (cdr (assoc 0 d)) "CIRCLE")
      (setq cirs (cons (list (car (cdr (assoc 10 d)))
                             (cadr (cdr (assoc 10 d)))
                             (cdr (assoc 40 d)))
                       cirs))))
  cirs)

;; 判断对象是否为圆孔/圆盘圆心处的正交 "+" 中心符号线 (含中心短十字与穿出圆周的延伸短线)
(defun hb:centermark-line-p (obj cirs / d p q x1 y1 x2 y2 hit c cx cy r atol ov u1 u2)
  (if cirs
    (progn
      (setq d (entget (vlax-vla-object->ename obj)))
      (if (= (cdr (assoc 0 d)) "LINE")
        (progn
          (setq p   (cdr (assoc 10 d))
                q   (cdr (assoc 11 d))
                x1  (car p)  y1 (cadr p)
                x2  (car q)  y2 (cadr q)
                hit nil)
          (while (and cirs (not hit))
            (setq c    (car cirs)
                  cirs (cdr cirs)
                  cx   (nth 0 c)
                  cy   (nth 1 c)
                  r    (nth 2 c)
                  atol (max 0.05 (min 0.25 (* 0.04 r)))
                  ov   (max 4.0 (* 0.65 r)))
            (cond
              ((and (> r atol)
                    (<= (abs (- y1 y2)) atol)
                    (<= (abs (- (* 0.5 (+ y1 y2)) cy)) atol))
                (setq u1 (- (min x1 x2) cx)
                      u2 (- (max x1 x2) cx))
                (if (and (>= u1 (- (+ r ov)))
                         (<= u2 (+ r ov))
                         (< (max u1 (- (- r atol))) (min u2 (- r atol))))
                  (setq hit T)))
              ((and (> r atol)
                    (<= (abs (- x1 x2)) atol)
                    (<= (abs (- (* 0.5 (+ x1 x2)) cx)) atol))
                (setq u1 (- (min y1 y2) cy)
                      u2 (- (max y1 y2) cy))
                (if (and (>= u1 (- (+ r ov)))
                         (<= u2 (+ r ov))
                         (< (max u1 (- (- r atol))) (min u2 (- r atol))))
                  (setq hit T)))))
          hit)))))

;; 判断直线/多段线是否含水平或垂直边 (2D 视图特征, 3D 等轴测图通常倾斜 30 度)
(defun hb:ortho-p (et d / p q dx dy pts i n ok)
  (cond
    ((= et "LINE")
      (setq p  (cdr (assoc 10 d)) q (cdr (assoc 11 d))
            dx (abs (- (car p) (car q)))
            dy (abs (- (cadr p) (cadr q))))
      (and (> (max dx dy) 1.0)
           (<= (min dx dy) (* 0.02 (max dx dy)))))
    ((= et "LWPOLYLINE")
      (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d))
            n   (length pts) i 0 ok nil)
      (while (and (not ok) (< i (1- n)))
        (setq p  (nth i pts) q (nth (1+ i) pts)
              dx (abs (- (car p) (car q)))
              dy (abs (- (cadr p) (cadr q)))
              i  (1+ i))
        (if (and (> (max dx dy) 1.0)
                 (<= (min dx dy) (* 0.02 (max dx dy))))
          (setq ok T)))
      ok)))

;; 画闭合矩形 (用于 HB_PDF_FRAME 和 HB_WARN)
(defun hb:draw-rect (ms box lay col / sa pl)
  (setq sa (vlax-make-safearray vlax-vbDouble '(0 . 7)))
  (vlax-safearray-fill sa
    (list (float (nth 0 box)) (float (nth 1 box))
          (float (nth 2 box)) (float (nth 1 box))
          (float (nth 2 box)) (float (nth 3 box))
          (float (nth 0 box)) (float (nth 3 box))))
  (setq pl (vl-catch-all-apply 'vla-AddLightWeightPolyline (list ms sa)))
  (if (not (vl-catch-all-error-p pl))
    (progn
      (vl-catch-all-apply 'vla-put-Closed (list pl :vlax-true))
      (if lay (vl-catch-all-apply 'vla-put-Layer (list pl lay)))
      (if col (vl-catch-all-apply 'vla-put-Color (list pl col)))
      pl)))

;; 写单行文字到模型空间
(defun hb:add-text (ms str pt h lay col / txt)
  (setq txt (vl-catch-all-apply 'vla-AddText
              (list ms str (vlax-3d-point pt) (float h))))
  (if (not (vl-catch-all-error-p txt))
    (progn
      (vl-catch-all-apply 'vla-put-StyleName (list txt "HB_TXT"))
      (if lay (vl-catch-all-apply 'vla-put-Layer (list txt lay)))
      (if col (vl-catch-all-apply 'vla-put-Color (list txt col)))
      txt)))

;; ==================== 标注与文字处理 ====================
(defun hb:find-h (s start)
  (vl-string-search "\\H" (strcase s) start))

;; 去掉写死的绝对字高代码 (\H2.5;), 保留相对的 (\H0.7x; 公差用, 忽略大小写)
(defun hb:strip-h (s / p q start code)
  (setq start 0)
  (while (and (setq p (hb:find-h s start))
              (setq q (vl-string-search ";" s p)))
    (setq code (substr s (+ p 3) (- q p 2)))
    (if (wcmatch (strcase code) "*X")
      (setq start (1+ q))
      (setq s (strcat (substr s 1 p) (substr s (+ q 2)))
            start p)))
  s)

(defun hb:fix-dim (obj h / saved orig-ovr s v p)
  (setq saved    (mapcar '(lambda (prop) (cons prop (hb:get obj prop))) *hb:keep*)
        orig-ovr (hb:get obj "TextOverride"))
  (foreach v (list (cons "StyleName" "HB_DIM") (cons "Layer" "HB_DIM")
                   (cons "Color" 256) (cons "ScaleFactor" 1.0)
                   (cons "TextStyle" "HB_TXT") (cons "TextHeight" h)
                   (cons "ArrowheadSize" (* h 0.8)) (cons "TextGap" (* h 0.25))
                   (cons "ExtensionLineOffset" (* h 0.25))
                   (cons "ExtensionLineExtend" (* h 0.5))
                   (cons "TextColor" 256) (cons "DimensionLineColor" 256)
                   (cons "ExtensionLineColor" 256)
                   (cons "Arrowhead1Type" 0) (cons "Arrowhead2Type" 0)
                   (cons "ArrowheadType" 0))
    (hb:put obj (car v) (cdr v)))
  (foreach p saved (hb:put obj (car p) (cdr p)))
  (setq s (if (and orig-ovr (/= orig-ovr "")) orig-ovr (hb:get obj "TextOverride")))
  (if (and s (/= s ""))
    (hb:put obj "TextOverride" (hb:strip-h s))))

;; 文字的实际显示高度 (考虑多行文字里的 \H / \h 代码)
(defun hb:text-h (obj / s p q code h)
  (setq h (hb:get obj "Height"))
  (if (null h) (setq h (hb:get obj "TextHeight")))
  (if (and h
           (setq s (hb:get obj "TextString"))
           (setq p (hb:find-h s 0))
           (setq q (vl-string-search ";" s p)))
    (progn
      (setq code (substr s (+ p 3) (- q p 2)))
      (setq h (if (wcmatch (strcase code) "*X")
                (* h (atof code))
                (atof code)))))
  h)

;; 去掉多行文字里的格式代码 (\f..; \H..; \p..; 等) 和花括号, \P 换行改为空格
(defun hb:plain (s / code p q)
  (if (null s) ""
    (progn
      (while (setq p (vl-string-search "\\P" s))
        (setq s (strcat (substr s 1 p) " " (substr s (+ p 3)))))
      (while (and (setq p (vl-string-search "\\p" s))
                  (setq q (vl-string-search ";" s p)))
        (setq s (strcat (substr s 1 p) (substr s (+ q 2)))))
      (foreach code '("\\F" "\\H" "\\W" "\\C" "\\Q" "\\T" "\\A")
        (while (and (setq p (vl-string-search code (strcase s)))
                    (setq q (vl-string-search ";" s p)))
          (setq s (strcat (substr s 1 p) (substr s (+ q 2))))))
      (hb:trim (vl-string-translate "{}" "  " s)))))

;; 折弯注释: 含角度特征且含关键词的短文字
(defun hb:bend-p (obj / u)
  (if (setq u (hb:get obj "TextString"))
    (progn
      (setq u (strcase (hb:plain u)))
      (and (> (strlen u) 0) (< (strlen u) 120)
           (wcmatch u (strcase *hb:bend-ang*))
           (wcmatch u (strcase *hb:bend-keys*))
           (not (wcmatch u "*±*,*公差*"))))))

;; 从可能包含首行文件名 (\P 或换行分隔) 的多行注释中精准提取"材质/厚度/数量"那一行供 BOM 解析
(defun hb:extract-label-line (raw / s p lines ln hit)
  (if (null raw) ""
    (progn
      (setq s raw)
      (while (setq p (vl-string-search "\\P" (strcase s)))
        (setq s (strcat (substr s 1 p) "\n" (substr s (+ p 3)))))
      (while (setq p (vl-string-search "\r" s))
        (setq s (strcat (substr s 1 p) "\n" (substr s (+ p 2)))))
      (setq lines nil)
      (while (setq p (vl-string-search "\n" s))
        (setq lines (cons (hb:plain (substr s 1 p)) lines)
              s     (substr s (+ p 2))))
      (setq lines (reverse (cons (hb:plain s) lines))
            hit   nil)
      (foreach ln lines
        (if (and (null hit)
                 (> (strlen ln) 0)
                 (wcmatch (strcase ln) (strcase *hb:label-pat*)))
          (setq hit ln)))
      (if hit hit (hb:plain raw)))))

;; "材质/厚度/数量" 那行文字 (如 SUS304/1.5mm/2PCS, 排除长段技术要求)
(defun hb:label-p (obj / s)
  (if (setq s (hb:get obj "TextString"))
    (progn
      (setq s (strcase (hb:plain s)))
      (and (> (strlen s) 0) (< (strlen s) 90)
           (wcmatch s (strcase *hb:label-pat*))
           (not (wcmatch s "*公差*,*未注*,*技术要求*,*表面处理*"))))))

;; 收集一张图里的标注和文字高度 (含图块内部, 按缩放比例换算)
(defun hb:scan (doc objs sc / obj kind name sub o hh)
  (foreach obj objs
    (setq kind (vla-get-ObjectName obj))
    (cond
      ((wcmatch kind "*Dimension*")
        (setq *hb:dims* (cons (cons obj sc) *hb:dims*)))
      ((wcmatch kind "*BlockReference")
        (setq name (vla-get-Name obj))
        (if (not (member name *hb:seen*))
          (progn
            (setq *hb:seen* (cons name *hb:seen*) sub nil)
            (vl-catch-all-apply
              '(lambda ()
                 (vlax-for o (vla-Item (vla-get-Blocks doc) name)
                   (setq sub (cons o sub))))
              nil)
            (if sub
              (hb:scan doc sub (* sc (abs (vla-get-XScaleFactor obj))))))))
      ((wcmatch kind "*Text,*MLeader")
        (if (and (setq hh (hb:text-h obj)) (> hh 0))
          (progn
            (setq *hb:all* (cons (* hh sc) *hb:all*))
            (if (hb:bend-p obj)
              (setq *hb:bend* (cons (* hh sc) *hb:bend*)))
            (if (hb:label-p obj)
              (setq *hb:lbl-h* (cons (* hh sc) *hb:lbl-h*)))))))))

(defun hb:collect (doc objs)
  (setq *hb:dims* nil *hb:bend* nil *hb:lbl-h* nil *hb:all* nil *hb:seen* nil)
  (hb:scan doc objs 1.0))

(defun hb:median (lst / sorted)
  (if lst
    (progn
      (setq sorted (hb:sort-keep lst '<))
      (nth (/ (length sorted) 2) sorted))))

(defun hb:apply (h / d)
  (foreach d *hb:dims*
    (hb:fix-dim (car d) (/ h (cdr d)))))

;; ==================== 几何与仿射变换工具 ====================
(defun hb:bbox (obj / mn mx)
  (if (not (vl-catch-all-error-p
             (vl-catch-all-apply 'vla-GetBoundingBox (list obj 'mn 'mx))))
    (progn
      (setq mn (vlax-safearray->list mn)
            mx (vlax-safearray->list mx))
      (list (car mn) (cadr mn) (car mx) (cadr mx)))))

(defun hb:box-area (b)
  (* (max 0.0 (- (nth 2 b) (nth 0 b))) (max 0.0 (- (nth 3 b) (nth 1 b)))))

(defun hb:box-union (a b)
  (cond
    ((null a) b)
    ((null b) a)
    (T (list (min (nth 0 a) (nth 0 b)) (min (nth 1 a) (nth 1 b))
             (max (nth 2 a) (nth 2 b)) (max (nth 3 a) (nth 3 b))))))

(defun hb:box-dist (a b / dx dy)
  (setq dx (max 0.0 (- (nth 0 a) (nth 2 b)) (- (nth 0 b) (nth 2 a)))
        dy (max 0.0 (- (nth 1 a) (nth 3 b)) (- (nth 1 b) (nth 3 a))))
  (sqrt (+ (* dx dx) (* dy dy))))

(defun hb:box-inter-area (a b / ix iy)
  (setq ix (- (min (nth 2 a) (nth 2 b)) (max (nth 0 a) (nth 0 b)))
        iy (- (min (nth 3 a) (nth 3 b)) (max (nth 1 a) (nth 1 b))))
  (if (and (> ix 0.0) (> iy 0.0)) (* ix iy) 0.0))

(defun hb:fr-inside (a b tol)
  (and (>= (nth 0 a) (- (nth 0 b) tol)) (>= (nth 1 a) (- (nth 1 b) tol))
       (<= (nth 2 a) (+ (nth 2 b) tol)) (<= (nth 3 a) (+ (nth 3 b) tol))))

;; 2D 仿射矩阵: (a b tx c d ty), x' = a*x + b*y + tx, y' = c*x + d*y + ty
(defun hb:mat-id () '(1.0 0.0 0.0 0.0 1.0 0.0))

(defun hb:mat-pt (m p / x y)
  (setq x (float (car p)) y (float (cadr p)))
  (list (+ (* (nth 0 m) x) (* (nth 1 m) y) (nth 2 m))
        (+ (* (nth 3 m) x) (* (nth 4 m) y) (nth 5 m))))

(defun hb:mat-mul (m1 m2)
  (list (+ (* (nth 0 m1) (nth 0 m2)) (* (nth 1 m1) (nth 3 m2)))
        (+ (* (nth 0 m1) (nth 1 m2)) (* (nth 1 m1) (nth 4 m2)))
        (+ (* (nth 0 m1) (nth 2 m2)) (* (nth 1 m1) (nth 5 m2)) (nth 2 m1))
        (+ (* (nth 3 m1) (nth 0 m2)) (* (nth 4 m1) (nth 3 m2)))
        (+ (* (nth 3 m1) (nth 1 m2)) (* (nth 4 m1) (nth 4 m2)))
        (+ (* (nth 3 m1) (nth 2 m2)) (* (nth 4 m1) (nth 5 m2)) (nth 5 m1))))

(defun hb:ins-mat (obj bd / ins sx sy rot org cs sn ox oy ix iy)
  (setq ins (vlax-safearray->list (vlax-variant-value (vla-get-InsertionPoint obj)))
        sx  (float (vla-get-XScaleFactor obj))
        sy  (float (vla-get-YScaleFactor obj))
        rot (float (vla-get-Rotation obj))
        org (vlax-safearray->list (vlax-variant-value (vla-get-Origin bd)))
        cs  (cos rot) sn (sin rot)
        ox  (float (car org)) oy (float (cadr org))
        ix  (float (car ins)) iy (float (cadr ins)))
  (list (* cs sx) (* (- sn) sy) (- ix (- (* cs sx ox) (* sn sy oy)))
        (* sn sx) (* cs sy)     (- iy (+ (* sn sx ox) (* cs sy oy)))))

(defun hb:mat-box (m b / p1 p2 p3 p4 xs ys)
  (setq p1 (hb:mat-pt m (list (nth 0 b) (nth 1 b)))
        p2 (hb:mat-pt m (list (nth 2 b) (nth 1 b)))
        p3 (hb:mat-pt m (list (nth 2 b) (nth 3 b)))
        p4 (hb:mat-pt m (list (nth 0 b) (nth 3 b)))
        xs (list (car p1) (car p2) (car p3) (car p4))
        ys (list (cadr p1) (cadr p2) (cadr p3) (cadr p4)))
  (list (apply 'min xs) (apply 'min ys) (apply 'max xs) (apply 'max ys)))

;; ==================== 图框识别 (v9: 共线合并 + 递归图块 + 覆盖率评分) ====================
(defun hb:pl-verts (en et / d pts v vd)
  (cond
    ((= et "LWPOLYLINE")
      (setq d (entget en))
      (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d)))
    ((= et "POLYLINE")
      (setq v (entnext en))
      (while (and v (/= (cdr (assoc 0 (setq vd (entget v)))) "SEQEND"))
        (if (= (cdr (assoc 0 vd)) "VERTEX")
          (setq pts (cons (cdr (assoc 10 vd)) pts)))
        (setq v (entnext v)))
      (reverse pts))))

;; 判断 4 顶点是否构成轴对齐矩形
(defun hb:fr-rect (pts closed tol / i p q ok)
  (cond
    ((and (= (length pts) 5) (< (distance (car pts) (last pts)) (max 0.05 tol)))
      (setq pts (reverse (cdr (reverse pts)))))
    ((and (= (length pts) 4) closed))
    (T (setq pts nil)))
  (if (= (length pts) 4)
    (progn
      (setq ok T i 0)
      (repeat 4
        (setq p (nth i pts)
              q (nth (rem (1+ i) 4) pts))
        (if (not (or (< (abs (- (car p) (car q))) tol)
                     (< (abs (- (cadr p) (cadr q))) tol)))
          (setq ok nil))
        (setq i (1+ i)))
      (if ok
        (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
              (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts)))))))

;; 合并共线水平或垂直线段: 每段 (u1 u2 c) -> 合并后 (u1 u2 c)
;; 支持被图幅分区刻度(1 2 3 4 / A B C D)打断的边线自动接通
(defun hb:merge-spans (segs tol minlen / sorted res grp cur-c s g mcur u1 u2 c)
  (if segs
    (progn
      (setq sorted (hb:sort-keep segs '(lambda (a b) (< (caddr a) (caddr b)))))
      ;; 按固定坐标 c 分组 (间隔 <= tol 归为同一直线)
      (setq grp nil cur-c nil res nil)
      (foreach s sorted
        (if (and grp (<= (abs (- (caddr s) cur-c)) tol))
          (setq grp (cons s grp))
          (progn
            (if grp
              (progn
                (setq grp (hb:sort-keep grp '(lambda (a b) (< (car a) (car b))))
                      mcur (car grp))
                (foreach g (cdr grp)
                  (if (<= (car g) (+ (cadr mcur) tol))
                    (setq mcur (list (car mcur) (max (cadr mcur) (cadr g)) (caddr mcur)))
                    (progn
                      (if (>= (- (cadr mcur) (car mcur)) minlen)
                        (setq res (cons mcur res)))
                      (setq mcur g))))
                (if (>= (- (cadr mcur) (car mcur)) minlen)
                  (setq res (cons mcur res)))))
            (setq grp (list s) cur-c (caddr s)))))
      (if grp
        (progn
          (setq grp (hb:sort-keep grp '(lambda (a b) (< (car a) (car b))))
                mcur (car grp))
          (foreach g (cdr grp)
            (if (<= (car g) (+ (cadr mcur) tol))
              (setq mcur (list (car mcur) (max (cadr mcur) (cadr g)) (caddr mcur)))
              (progn
                (if (>= (- (cadr mcur) (car mcur)) minlen)
                  (setq res (cons mcur res)))
                (setq mcur g))))
          (if (>= (- (cadr mcur) (car mcur)) minlen)
            (setq res (cons mcur res)))))
      res)))

;; 检查垂直合并边列表里有没有 x≈xx 且覆盖 [ylo, yhi] 的边
(defun hb:span-covers (vs xx ylo yhi tol)
  (vl-some
    '(lambda (v)
       (and (<= (abs (- (caddr v) xx)) tol)
            (<= (car v) (+ ylo tol))
            (>= (cadr v) (- yhi tol))))
    vs))

;; 收集一个图块定义里的可见图元中心、可见总范围、以及所有边线/矩形候选 (递归进入嵌套图块)
(defun hb:fr-collect-deep (doc objs lay-map mat depth / o en d et fl pts tpts
                           p q r b n i bd nm sub sub-m sub-o)
  (foreach o objs
    (setq r nil b nil)
    (if (hb:ent-vis-p o lay-map)
      (progn
        (setq en (vlax-vla-object->ename o)
              d  (entget en)
              et (cdr (assoc 0 d)))
        (cond
          ((= et "LINE")
            (setq p (hb:mat-pt mat (cdr (assoc 10 d)))
                  q (hb:mat-pt mat (cdr (assoc 11 d)))
                  b (list (min (car p) (car q)) (min (cadr p) (cadr q))
                          (max (car p) (car q)) (max (cadr p) (cadr q))))
            (setq *hb:fc-vis* (hb:box-union *hb:fc-vis* b)
                  *hb:fc-pts* (cons (list (/ (+ (car p) (car q)) 2.0)
                                          (/ (+ (cadr p) (cadr q)) 2.0))
                                    *hb:fc-pts*)
                  *hb:fc-segs* (cons (list p q) *hb:fc-segs*)))
          ((member et '("LWPOLYLINE" "POLYLINE"))
            (setq fl   (cdr (assoc 70 d))
                  pts  (hb:pl-verts en et)
                  tpts (mapcar '(lambda (pt) (hb:mat-pt mat pt)) pts))
            (if tpts
              (progn
                (setq b (hb:bbox o))
                (setq b (if b (hb:mat-box mat b)
                          (list (apply 'min (mapcar 'car tpts))
                                (apply 'min (mapcar 'cadr tpts))
                                (apply 'max (mapcar 'car tpts))
                                (apply 'max (mapcar 'cadr tpts)))))
                (setq *hb:fc-vis* (hb:box-union *hb:fc-vis* b)
                      *hb:fc-pts* (cons (list (/ (+ (nth 0 b) (nth 2 b)) 2.0)
                                              (/ (+ (nth 1 b) (nth 3 b)) 2.0))
                                        *hb:fc-pts*))
                (if (setq r (hb:fr-rect tpts (and fl (= 1 (logand 1 fl))) 1.0))
                  (setq *hb:fc-cands* (cons r *hb:fc-cands*)))
                ;; 同时把多段线的各条直边也喂给共线合并器 (兼容缺口/非闭合/带分区刻度的图框多段线)
                (setq n (length tpts) i 0)
                (while (< i (1- n))
                  (setq *hb:fc-segs* (cons (list (nth i tpts) (nth (1+ i) tpts)) *hb:fc-segs*)
                        i (1+ i)))
                (if (and fl (= 1 (logand 1 fl)) (> n 2))
                  (setq *hb:fc-segs* (cons (list (last tpts) (car tpts)) *hb:fc-segs*))))))
          ((= et "INSERT")
            (setq nm (vla-get-Name o))
            (if (setq b (hb:bbox o))
              (progn
                (setq r (hb:mat-box mat b))
                (if (wcmatch (strcase nm) "*图框*,*图幅*,*FRAME*,*BORDER*,*SHEET*,*FORMAT*,*A0*,*A1*,*A2*,*A3*,*A4*")
                  (setq *hb:fc-cands* (cons r *hb:fc-cands*)))))
            (if (< depth 3)
              (vl-catch-all-apply
                '(lambda ()
                   (setq bd (vla-Item (vla-get-Blocks doc) nm)
                         sub nil)
                   (vlax-for sub-o bd (setq sub (cons sub-o sub)))
                   (if sub
                     (progn
                       (setq sub-m (hb:mat-mul mat (hb:ins-mat o bd)))
                       (hb:fr-collect-deep doc sub lay-map sub-m (1+ depth)))))
                nil)
              (if r
                (setq *hb:fc-vis* (hb:box-union *hb:fc-vis* r)
                      *hb:fc-pts* (cons (list (/ (+ (nth 0 r) (nth 2 r)) 2.0)
                                              (/ (+ (nth 1 r) (nth 3 r)) 2.0))
                                        *hb:fc-pts*)))))
          (T
            (if (setq b (hb:bbox o))
              (progn
                (setq r (hb:mat-box mat b))
                (setq *hb:fc-vis* (hb:box-union *hb:fc-vis* r)
                      *hb:fc-pts* (cons (list (/ (+ (nth 0 r) (nth 2 r)) 2.0)
                                              (/ (+ (nth 1 r) (nth 3 r)) 2.0))
                                        *hb:fc-pts*))))))))))

;; 计算候选矩形覆盖了多少比例的可见图元 (排除内部小零件视图被误认成图框!)
(defun hb:fr-coverage (r pts tol / hit p x1 y1 x2 y2)
  (if (null pts) 0.0
    (progn
      (setq hit 0
            x1 (- (nth 0 r) tol) y1 (- (nth 1 r) tol)
            x2 (+ (nth 2 r) tol) y2 (+ (nth 3 r) tol))
      (foreach p pts
        (if (and (>= (car p) x1) (<= (car p) x2)
                 (>= (cadr p) y1) (<= (cadr p) y2))
          (setq hit (1+ hit))))
      (/ (float hit) (float (length pts))))))

;; 从图块 tmp 中识别: 返回 (真实图框外框或nil 真实可见总范围或nil)
;; 坐标系均为"图块放在原点时"的世界坐标
(defun hb:analyze-frame (doc tmp lay-map / res bd objs o org vis-w vis-h vis-sz
                         tol minlen seg p q hs vs a b rest ylo yhi r cands
                         good best best-a w h ratio cov)
  (setq res
    (vl-catch-all-apply
      '(lambda ()
         (setq bd (vla-Item (vla-get-Blocks doc) (vl-filename-base tmp)))
         (vlax-for o bd (setq objs (cons o objs)))
         (setq org (vlax-safearray->list (vlax-variant-value (vla-get-Origin bd))))
         (setq *hb:fc-vis* nil *hb:fc-pts* nil *hb:fc-segs* nil *hb:fc-cands* nil)
         (hb:fr-collect-deep doc objs lay-map (hb:mat-id) 0)
         (if *hb:fc-vis*
           (progn
             (setq vis-w  (- (nth 2 *hb:fc-vis*) (nth 0 *hb:fc-vis*))
                   vis-h  (- (nth 3 *hb:fc-vis*) (nth 1 *hb:fc-vis*))
                   vis-sz (max vis-w vis-h 10.0)
                   tol    (max 0.5 (min 5.0 (* 0.003 vis-sz)))
                   minlen (max 5.0 (* 0.05 (min vis-w vis-h)))
                   hs nil vs nil)
             ;; 收集所有近似水平/垂直边并共线合并 (解决图幅分区刻度打断边线的问题)
             (foreach seg *hb:fc-segs*
               (setq p (car seg) q (cadr seg))
               (cond
                 ((and (<= (abs (- (cadr p) (cadr q))) tol)
                       (> (abs (- (car p) (car q))) 0.5))
                   (setq hs (cons (list (min (car p) (car q))
                                        (max (car p) (car q))
                                        (/ (+ (cadr p) (cadr q)) 2.0))
                                  hs)))
                 ((and (<= (abs (- (car p) (car q))) tol)
                       (> (abs (- (cadr p) (cadr q))) 0.5))
                   (setq vs (cons (list (min (cadr p) (cadr q))
                                        (max (cadr p) (cadr q))
                                        (/ (+ (car p) (car q)) 2.0))
                                  vs)))))
             (setq hs (hb:merge-spans hs tol minlen)
                   vs (hb:merge-spans vs tol minlen)
                   cands *hb:fc-cands*)
             ;; 水平边配对 + 垂直边校验
             (if hs
               (setq hs (hb:sort-keep hs '(lambda (u v) (< (car u) (car v))))))
             (while hs
               (setq a (car hs) rest (cdr hs))
               (while (and rest (<= (- (car (car rest)) (car a)) (* 2.0 tol)))
                 (setq b (car rest) rest (cdr rest))
                 (if (and (<= (abs (- (cadr a) (cadr b))) (* 2.0 tol))
                          (>= (abs (- (caddr a) (caddr b))) minlen))
                   (progn
                     (setq ylo (min (caddr a) (caddr b))
                           yhi (max (caddr a) (caddr b)))
                     (if (and (hb:span-covers vs (car a)  ylo yhi (* 2.0 tol))
                              (hb:span-covers vs (cadr a) ylo yhi (* 2.0 tol)))
                       (setq cands (cons (list (car a) ylo (cadr a) yhi) cands))))))
               (setq hs (cdr hs)))
             ;; 筛选有效图框: 宽高比 1.1~2.4, 短边 >= 10, 且必须包住 >= 55% 的可见图元!
             (setq good nil)
             (foreach r cands
               (setq w (- (nth 2 r) (nth 0 r))
                     h (- (nth 3 r) (nth 1 r)))
               (if (and (>= (min w h) 10.0)
                        (<= 1.1 (setq ratio (/ (max w h) (min w h))) 2.4))
                 (progn
                   (setq cov (hb:fr-coverage r *hb:fc-pts* (* 2.0 tol)))
                   (if (>= cov 0.55)
                     (setq good (cons (cons r cov) good))))))
             ;; 若覆盖率>=55%的候选有多个(如外框+内框), 优先取最外层(面积最大且覆盖率接近最高)
             (setq best nil best-a -1.0)
             (foreach r good
               (if (> (hb:box-area (car r)) best-a)
                 (setq best (car r) best-a (hb:box-area (car r)))))
             (list (if best
                     (list (- (nth 0 best) (car org)) (- (nth 1 best) (cadr org))
                           (- (nth 2 best) (car org)) (- (nth 3 best) (cadr org))))
                   (list (- (nth 0 *hb:fc-vis*) (car org)) (- (nth 1 *hb:fc-vis*) (cadr org))
                         (- (nth 2 *hb:fc-vis*) (car org)) (- (nth 3 *hb:fc-vis*) (cadr org)))))))
      nil))
  (if (and res (not (vl-catch-all-error-p res))) res (list nil nil)))

;; ==================== 展开图识别 (v9: 去框去标题栏 + 紧致几何聚类 + 内部孔洞吸收) ====================
(defun hb:blk-bend-p (doc obj / found o)
  (vl-catch-all-apply
    '(lambda ()
       (vlax-for o (vla-Item (vla-get-Blocks doc) (vla-get-Name obj))
         (if (and (not found)
                  (wcmatch (vla-get-ObjectName o) "*Text,*MLeader")
                  (hb:bend-p o))
           (setq found T))))
    nil)
  found)

(defun hb:pl-has-bulge (d)
  (vl-some '(lambda (x) (and (= (car x) 42) (/= (cdr x) 0.0))) d))

;; 判断几何对象是否属于图框边线/图幅刻度 (放在外框 1.5% 边缘带内的边线或超长边)
(defun hb:on-frame-edge-p (b fb fw fh / m)
  (setq m (max 1.0 (* 0.035 (min fw fh))))
  (or (>= (- (nth 2 b) (nth 0 b)) (* 0.75 fw))
      (>= (- (nth 3 b) (nth 1 b)) (* 0.75 fh))
      ;; 整条线/块完全贴在图框四条边带内 (如外框线、内框线、A/B/C/D 1/2/3/4 分区线)
      (<= (nth 2 b) (+ (nth 0 fb) m))
      (>= (nth 0 b) (- (nth 2 fb) m))
      (<= (nth 3 b) (+ (nth 1 fb) m))
      (>= (nth 1 b) (- (nth 3 fb) m))))

;; 判断外框是否落在右下角标题栏区域 (紧贴右下角且偏小)
(defun hb:in-titleblock-p (b fb fw fh)
  (and (>= (nth 0 b) (+ (nth 0 fb) (* 0.45 fw)))
       (<= (nth 3 b) (+ (nth 1 fb) (* 0.30 fh)))
       (>= (nth 2 b) (- (nth 2 fb) (* 0.08 fw)))
       (<= (nth 1 b) (+ (nth 1 fb) (* 0.08 fh)))))

;; 并查集 (路径压缩)
(defun hb:uf-find (par i / p)
  (while (/= (setq p (vlax-safearray-get-element par i)) i)
    (vlax-safearray-put-element par i (vlax-safearray-get-element par p))
    (setq i (vlax-safearray-get-element par i)))
  i)

(defun hb:uf-union (par i j / ri rj)
  (setq ri (hb:uf-find par i) rj (hb:uf-find par j))
  (if (/= ri rj) (vlax-safearray-put-element par ri rj)))

;; 在图块 tmp 里定位展开图 (v10: 材质行精准对齐 + 附近标注 + 2D真圆/正交边加分 + 3D等轴测椭圆惩罚)
;; fb-rel 是"图块放在原点时"的图框外框 (x1 y1 x2 y2)
;; 返回 (展开图外框或nil 材质行外框或nil 材质行文本或nil 比例因子 比例来源"near"/"all"/nil)
(defun hb:flat-find (doc tmp fb-rel lay-map / res bd o objs org fb fw fh fsize farea
                     geos bends lbs dims d et pts b is-bend is-3d is-cir is-orth is-mag
                     ltxt raw-s has-laser-kw lf db n par i j a b2 rest lst g pairs pr cl cur r
                     cands c score best-sc seed cb bn-cnt bg-cnt ell-cnt cir-cnt
                     orth-cnt mag-cnt dim-cnt has-lbl best-lsc lmax x-ov lbl-w x-al lsc
                     area u merged u-area ca inter lbl lbl-txt best-d dist
                     u-sz touch-lfs near-lfs all-lfs d-dim lf-val lf-src pad)
  (setq res
    (vl-catch-all-apply
      '(lambda ()
         (setq bd  (vla-Item (vla-get-Blocks doc) (vl-filename-base tmp))
               org (vlax-safearray->list (vlax-variant-value (vla-get-Origin bd)))
               ;; 把图框换算回图块定义内部坐标
               fb  (list (+ (nth 0 fb-rel) (car org)) (+ (nth 1 fb-rel) (cadr org))
                         (+ (nth 2 fb-rel) (car org)) (+ (nth 3 fb-rel) (cadr org)))
               fw    (max 1.0 (- (nth 2 fb) (nth 0 fb)))
               fh    (max 1.0 (- (nth 3 fb) (nth 1 fb)))
               fsize (max fw fh)
               farea (* fw fh))
         (vlax-for o bd (setq objs (cons o objs)))
         ;; 分类收集: 只把"非图框的几何图元"送进聚类, 文字/标注/图块单独做打分信号 (绝不桥接视图!)
         (foreach o objs
           (if (hb:ent-vis-p o lay-map)
             (progn
               (setq d  (entget (vlax-vla-object->ename o))
                     et (cdr (assoc 0 d)))
               (cond
                 ((wcmatch (vla-get-ObjectName o) "*Dimension*")
                   (setq lf (hb:get o "LinearScaleFactor")
                         db (hb:bbox o))
                   (if (and (numberp lf) (> (abs lf) 0.0001) db)
                     (setq dims (cons (cons db (abs lf)) dims))))
                 ((member et '("LINE" "LWPOLYLINE" "ARC" "CIRCLE" "POLYLINE" "SPLINE" "ELLIPSE"))
                   (setq b (cond
                             ((= et "LINE")
                               (setq pts (list (cdr (assoc 10 d)) (cdr (assoc 11 d))))
                               (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
                                     (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts))))
                             ((and (= et "LWPOLYLINE") (not (hb:pl-has-bulge d)))
                               (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d)))
                               (if pts
                                 (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
                                       (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts)))))
                             (T (hb:bbox o))))
                   (if (and b (not (hb:on-frame-edge-p b fb fw fh)))
                     (setq is-bend (hb:bend-geo-p o lay-map)
                           is-3d   (if (member et '("ELLIPSE" "SPLINE")) T nil)
                           is-cir  (= et "CIRCLE")
                           is-orth (hb:ortho-p et d)
                           is-mag  (hb:mag-bend-p o lay-map)
                           geos    (cons (list (nth 0 b) (nth 1 b) (nth 2 b) (nth 3 b)
                                               is-bend is-3d is-cir is-orth is-mag)
                                         geos))))
                 ((member et '("TEXT" "MTEXT" "MULTILEADER"))
                   (if (setq b (hb:bbox o))
                     (progn
                       (setq raw-s (hb:get o "TextString"))
                       (if (and raw-s (wcmatch (strcase (hb:plain raw-s)) "*激光下料*"))
                         (setq has-laser-kw T))
                       (if (hb:bend-p o)
                         (setq bends (cons b bends)))
                       (if (hb:label-p o)
                         (progn
                           (setq ltxt (hb:extract-label-line raw-s))
                           (setq lbs (cons (cons b ltxt) lbs)))))))
                 ((= et "INSERT")
                   (if (and (setq b (hb:bbox o))
                            (< (hb:box-area b) (* 0.45 farea))
                            (hb:blk-bend-p doc o))
                     (setq bends (cons b bends))))))))
         (if geos
           (progn
             ;; 仅对几何图元做紧致聚类 (间距 0.5% 图框尺寸, 防止把相邻视图黏在一起)
             (setq geos (hb:sort-keep geos '(lambda (p q) (< (nth 0 p) (nth 0 q))))
                   n    (length geos)
                   g    (max 1.0 (* 0.005 fsize))
                   par  (vlax-make-safearray vlax-vbLong (cons 0 (1- n))))
             (setq i 0)
             (repeat n
               (vlax-safearray-put-element par i i)
               (setq i (1+ i)))
             (setq lst geos i 0)
             (while lst
               (setq a (car lst) rest (cdr lst) j (1+ i))
               (while (and rest (<= (nth 0 (car rest)) (+ (nth 2 a) g)))
                 (setq b2 (car rest))
                 (if (and (<= (nth 1 b2) (+ (nth 3 a) g))
                          (>= (nth 3 b2) (- (nth 1 a) g)))
                   (hb:uf-union par i j))
                 (setq rest (cdr rest) j (1+ j)))
               (setq lst (cdr lst) i (1+ i)))
             ;; O(N log N) 线性归堆:
             ;; (0:根 1:x1 2:y1 3:x2 4:y2 5:彩虚线数 6:总数 7:3D椭圆样条数 8:真圆数 9:正交边数 10:强折弯线数)
             (setq i 0 pairs nil)
             (foreach a geos
               (setq pairs (cons (cons (hb:uf-find par i) a) pairs)
                     i (1+ i)))
             (setq pairs (hb:sort-keep pairs '(lambda (p q) (< (car p) (car q)))))
             (setq cl nil cur nil)
             (foreach pr pairs
               (setq r (car pr) a (cdr pr))
               (if (and cur (= (car cur) r))
                 (setq cur (list r
                                 (min (nth 1 cur) (nth 0 a))
                                 (min (nth 2 cur) (nth 1 a))
                                 (max (nth 3 cur) (nth 2 a))
                                 (max (nth 4 cur) (nth 3 a))
                                 (+ (nth 5 cur)  (if (nth 4 a) 1 0))
                                 (1+ (nth 6 cur))
                                 (+ (nth 7 cur)  (if (nth 5 a) 1 0))
                                 (+ (nth 8 cur)  (if (nth 6 a) 1 0))
                                 (+ (nth 9 cur)  (if (nth 7 a) 1 0))
                                 (+ (nth 10 cur) (if (nth 8 a) 1 0))))
                 (progn
                   (if cur (setq cl (cons cur cl)))
                   (setq cur (list r (nth 0 a) (nth 1 a) (nth 2 a) (nth 3 a)
                                   (if (nth 4 a) 1 0) 1
                                   (if (nth 5 a) 1 0) (if (nth 6 a) 1 0)
                                   (if (nth 7 a) 1 0) (if (nth 8 a) 1 0))))))
             (if cur (setq cl (cons cur cl)))
             ;; 过滤掉过大的整图堆 & 明显落在右下角标题栏里的堆
             (setq cands nil)
             (foreach c cl
               (setq cb (list (nth 1 c) (nth 2 c) (nth 3 c) (nth 4 c))
                     area (hb:box-area cb))
               (if (and (< area (* 0.60 farea))
                        (>= area (* 0.0005 farea))
                        (not (hb:in-titleblock-p cb fb fw fh)))
                 (setq cands (cons c cands))))
             ;; 综合打分选展开图 (合并内部孔洞特征后再评, 绝不向外串联相邻视图)
             (setq seed nil best-sc 0.0
                   lmax (max 10.0 (* 0.22 fsize)))
             (foreach c cands
               (setq cb       (list (nth 1 c) (nth 2 c) (nth 3 c) (nth 4 c))
                     bg-cnt   (nth 5 c)
                     ell-cnt  (nth 7 c)
                     cir-cnt  (nth 8 c)
                     orth-cnt (nth 9 c)
                     mag-cnt  (nth 10 c)
                     bn-cnt   0
                     dim-cnt  0
                     has-lbl  nil
                     best-lsc 0.0)
               ;; 把落在 cb 内部的孤立孔洞/内部折弯线/椭圆特征也计入 cb
               (foreach a cl
                 (if (/= (car a) (car c))
                   (progn
                     (setq b2 (list (nth 1 a) (nth 2 a) (nth 3 a) (nth 4 a)))
                     (if (hb:fr-inside b2 cb (max 1.0 (* 0.005 fsize)))
                       (setq bg-cnt   (+ bg-cnt   (nth 5 a))
                             ell-cnt  (+ ell-cnt  (nth 7 a))
                             cir-cnt  (+ cir-cnt  (nth 8 a))
                             orth-cnt (+ orth-cnt (nth 9 a))
                             mag-cnt  (+ mag-cnt  (nth 10 a)))))))
               ;; 1) 折弯注释
               (foreach a bends
                 (if (<= (hb:box-dist cb a) (max 5.0 (* 0.045 fsize)))
                   (setq bn-cnt (1+ bn-cnt))))
               ;; 2) 紧邻的尺寸标注 (2D 工程视图强特征, 3D 等轴测图几乎不标尺寸)
               (foreach a dims
                 (if (<= (hb:box-dist cb (car a)) (max 10.0 (* 0.08 fsize)))
                   (setq dim-cnt (1+ dim-cnt))))
               ;; 3) 材质/厚度/数量行: 距离越近分越高 + 水平正对(正上方/正下方)大幅加分
               (foreach a lbs
                 (setq dist (hb:box-dist cb (car a)))
                 (if (<= dist lmax)
                   (progn
                     (setq has-lbl T
                           x-ov  (- (min (nth 2 cb) (nth 2 (car a)))
                                    (max (nth 0 cb) (nth 0 (car a))))
                           lbl-w (max 1.0 (min (- (nth 2 cb) (nth 0 cb))
                                               (- (nth 2 (car a)) (nth 0 (car a)))))
                           x-al  (if (> x-ov 0.0) (min 1.0 (/ x-ov lbl-w)) 0.0)
                           lsc   (+ (* 60.0 (- 1.0 (/ dist lmax)))
                                    (* 60.0 x-al)))
                     (if (> lsc best-lsc) (setq best-lsc lsc)))))
               ;; 必须至少具备一项展开图锚点 (折弯注释 / 近邻材质行 / 强折弯线), 防止误抓装配图三视图
               (if (or (> bn-cnt 0) has-lbl (>= mag-cnt 1))
                 (progn
                   (setq score
                     (+ (* 120.0 bn-cnt)
                        best-lsc
                        (if (> bg-cnt 0) (+ 15.0 (min 35.0 (* 4.0 bg-cnt))) 0.0)
                        (if (and (> bn-cnt 0) (> bg-cnt 0)) 50.0 0.0)
                        (if (> dim-cnt 0) (+ 45.0 (min 25.0 (* 5.0 dim-cnt))) 0.0)
                        (if (> cir-cnt 0) 15.0 0.0)
                        (if (> orth-cnt 0) 8.0 0.0)
                        ;; 3D 等轴测投影惩罚: 圆孔投影成椭圆且无真圆、无折弯注释
                        (if (and (> ell-cnt 0) (= cir-cnt 0) (= bn-cnt 0))
                          (- (+ 50.0 (min 30.0 (* 10.0 ell-cnt))))
                          0.0)))
                   (if (and (>= score 25.0)
                            (or (> score best-sc)
                                (and (= score best-sc)
                                     (> (hb:box-area cb) (if seed (hb:box-area seed) 0.0)))))
                     (setq best-sc score seed cb)))))
             ;; 兜底 1: 若仍未达标但存在材质行, 优先在非3D候选里找离材质行最近的一堆
             (if (and (null seed) lbs cands)
               (progn
                 (setq best-d 1e99)
                 (foreach c cands
                   (if (not (and (> (nth 7 c) 0) (= (nth 8 c) 0)))
                     (progn
                       (setq cb (list (nth 1 c) (nth 2 c) (nth 3 c) (nth 4 c)))
                       (foreach a lbs
                         (setq dist (hb:box-dist cb (car a)))
                         (if (< dist best-d) (setq best-d dist seed cb))))))
                 (if (> best-d (* 0.22 fsize)) (setq seed nil))))
             ;; 兜底 2: 无折弯注释且未加材质行的精简 2 视图激光平板 (<=2 个视图堆或顶部工序含"激光下料")
             (if (and (null seed) cands (or has-laser-kw (<= (length cands) 2)))
               (progn
                 (setq best-sc 0.0)
                 (foreach c cands
                   (setq cb       (list (nth 1 c) (nth 2 c) (nth 3 c) (nth 4 c))
                         ell-cnt  (nth 7 c)
                         cir-cnt  (nth 8 c)
                         orth-cnt (nth 9 c)
                         dim-cnt  0)
                   (foreach a cl
                     (if (/= (car a) (car c))
                       (progn
                         (setq b2 (list (nth 1 a) (nth 2 a) (nth 3 a) (nth 4 a)))
                         (if (hb:fr-inside b2 cb (max 1.0 (* 0.005 fsize)))
                           (setq ell-cnt  (+ ell-cnt  (nth 7 a))
                                 cir-cnt  (+ cir-cnt  (nth 8 a))
                                 orth-cnt (+ orth-cnt (nth 9 a)))))))
                   (foreach a dims
                     (if (<= (hb:box-dist cb (car a)) (max 10.0 (* 0.08 fsize)))
                       (setq dim-cnt (1+ dim-cnt))))
                   (if (and (> dim-cnt 0)
                            (or (> orth-cnt 0) (> cir-cnt 0))
                            (not (and (> ell-cnt 0) (= cir-cnt 0))))
                     (progn
                       (setq score (+ (* 40.0 dim-cnt)
                                      (if (> cir-cnt 0) 20.0 0.0)
                                      (if (> orth-cnt 0) 15.0 0.0)))
                       (if (> score best-sc)
                         (setq best-sc score seed cb)))))))
             (setq lf-val 1.0 lf-src nil)
             (if seed
               (progn
                 ;; 只吸收"至少 60% 面积在 seed 内部"的小子堆 (吸收孔/折弯线, 绝不吞并隔壁视图!)
                 (setq u seed merged T)
                 (while merged
                   (setq merged nil u-area (hb:box-area u))
                   (foreach c cl
                     (setq cb (list (nth 1 c) (nth 2 c) (nth 3 c) (nth 4 c))
                           ca (hb:box-area cb))
                     (if (and (> ca 0.0)
                              (<= ca u-area)
                              (not (hb:fr-inside cb u 0.01))
                              (not (hb:in-titleblock-p cb fb fw fh)))
                       (progn
                         (setq inter (hb:box-inter-area cb u))
                         (if (>= (/ inter ca) 0.60)
                           (setq u (hb:box-union u cb) merged T))))))
                 ;; 找离展开图最近的材质/厚度/数量文字 (即使在展开图内部也保留, 供 Mat 模式精准复制)
                 (setq best-d 1e99 lbl nil lbl-txt nil)
                 (foreach a lbs
                   (setq dist (hb:box-dist u (car a)))
                   (if (< dist best-d)
                     (setq best-d dist lbl (car a) lbl-txt (cdr a))))
                 (if (> best-d (* 0.25 fsize))
                   (setq lbl nil lbl-txt nil))
                 ;; 检查展开图附近的标注比例因子 (1:1 还原用: 优先取紧贴展开图自身 <=6% 跨度的标注, 防独立比例剖视图串扰)
                 (setq u-sz      (max (- (nth 2 u) (nth 0 u)) (- (nth 3 u) (nth 1 u)))
                       touch-lfs nil
                       near-lfs  nil
                       all-lfs   nil)
                 (foreach a dims
                   (setq all-lfs (cons (cdr a) all-lfs)
                         d-dim   (hb:box-dist u (car a)))
                   (if (<= d-dim (max 4.0 (* 0.06 u-sz)))
                     (setq touch-lfs (cons (cdr a) touch-lfs)))
                   (if (<= d-dim (max 20.0 (* 0.25 u-sz)))
                     (setq near-lfs (cons (cdr a) near-lfs))))
                 (cond
                   (touch-lfs (setq lf-val (hb:median touch-lfs) lf-src "near"))
                   (near-lfs  (setq lf-val (hb:median near-lfs)  lf-src "near"))
                   (all-lfs   (setq lf-val (hb:median all-lfs)   lf-src "all")))
                 (setq pad 0.5)
                 (list (list (- (nth 0 u) pad (car org)) (- (nth 1 u) pad (cadr org))
                             (+ (nth 2 u) pad (- (car org))) (+ (nth 3 u) pad (- (cadr org))))
                       (if lbl
                         (list (- (nth 0 lbl) pad (car org)) (- (nth 1 lbl) pad (cadr org))
                               (+ (nth 2 lbl) pad (- (car org))) (+ (nth 3 lbl) pad (- (cadr org)))))
                       lbl-txt lf-val lf-src))
               ;; 没找到展开图, 仍带回材质行文本供 BOM 记录
               (list nil nil (if lbs (cdr (car lbs))) 1.0 nil)))))
      nil))
  (if (and res (not (vl-catch-all-error-p res))) res (list nil nil nil 1.0 nil)))

;; 展开图 + (带材质行模式下)材质行的合并外框 (原点坐标)
(defun hb:flat-comb (fp lb)
  (if (and (/= *hb:flat* "Geo") lb)
    (hb:box-union fp lb)
    fp))

;; 直接从分解后的 objs 中精准筛选并复制展开图 (免疫视口盲区!)
;; *hb:flat* 模式:
;;   "Mat"  = 仅白线图形 + 材质/厚度/数量文字 (默认, 最干净!)
;;   "Text" = 白线图形 + 展开图内文字(折弯注释) + 材质行
;;   "Geo"  = 仅白线图形
(defun hb:copy-flat (objs fb fp lb dx dy g1 sc lay-map / fp-now lb-now cb src-pt dst-pt
                     tol geo-types txt-types lay-pat txt-lay
                     geo-in cirs geo-wl geo-wa geo-l geo-a geo-pick txt-m
                     o et ob cp n is-w lay-ok)
  (setq fp-now (list (+ (nth 0 fp) dx) (+ (nth 1 fp) dy)
                     (+ (nth 2 fp) dx) (+ (nth 3 fp) dy))
        lb-now (if lb
                 (list (+ (nth 0 lb) dx) (+ (nth 1 lb) dy)
                       (+ (nth 2 lb) dx) (+ (nth 3 lb) dy)))
        cb     (hb:flat-comb fp lb)
        src-pt (vlax-3d-point
                 (list (+ (/ (+ (nth 0 cb) (nth 2 cb)) 2.0) dx)
                       (+ (nth 3 cb) dy)
                       0.0))
        dst-pt (vlax-3d-point
                 (list (+ (/ (+ (nth 0 fb) (nth 2 fb)) 2.0) dx)
                       (- (+ (nth 1 fb) dy) g1)
                       0.0))
        tol    (max 1.0 (* 0.008 (max (- (nth 2 fp) (nth 0 fp))
                                      (- (nth 3 fp) (nth 1 fp)))))
        geo-types '("LINE" "ARC" "CIRCLE" "LWPOLYLINE" "POLYLINE" "SPLINE" "ELLIPSE")
        txt-types '("TEXT" "MTEXT" "MULTILEADER")
        lay-pat   (if *hb:flat-layers* (strcase *hb:flat-layers*))
        txt-lay   (cond (*hb:flat-txt-layer*) (*hb:flat-dest-layer*))
        geo-in nil cirs nil
        geo-wl nil geo-wa nil geo-l nil geo-a nil txt-m nil n 0
        *hb:flat-fallback* nil
        *hb:last-cut-box*  nil)
  (foreach o objs
    (if (hb:ent-vis-p o lay-map)
      (progn
        (setq et (cdr (assoc 0 (entget (vlax-vla-object->ename o)))))
        (cond
          ((member et geo-types)
            (if (and (setq ob (hb:bbox o)) (hb:fr-inside ob fp-now tol))
              (setq geo-in (cons o geo-in))))
          ((and (= *hb:flat* "Mat") (member et txt-types))
            ;; Mat 模式: 只复制匹配材质/厚度/数量的那行文字 (绝不复制折弯注释/图块!)
            (if (and (hb:label-p o)
                     (setq ob (hb:bbox o))
                     (or (and lb-now (hb:fr-inside ob lb-now (* 2.0 tol)))
                         (hb:fr-inside ob fp-now tol)))
              (setq txt-m (cons o txt-m))))
          ((and (= *hb:flat* "Text") (member et (cons "INSERT" txt-types)))
            (if (and (setq ob (hb:bbox o))
                     (or (hb:fr-inside ob fp-now tol)
                         (and lb-now (member et txt-types)
                              (hb:fr-inside ob lb-now (* 2.0 tol)))))
              (setq txt-m (cons o txt-m))))))))
  ;; 提取展开图内全部圆孔/圆盘, 过滤圆心 "+" 中心符号线, 并要求白色连续实线 (排除白色虚线/中心线折弯线)
  (setq cirs (hb:collect-circles geo-in))
  (foreach o (reverse geo-in)
    (if (not (hb:centermark-line-p o cirs))
      (progn
        (setq lay-ok (or (null lay-pat)
                         (wcmatch (strcase (vla-get-Layer o)) lay-pat))
              is-w   (hb:white-cut-p o lay-map))
        (setq geo-a (cons o geo-a))
        (if lay-ok (setq geo-l (cons o geo-l)))
        (if is-w   (setq geo-wa (cons o geo-wa)))
        (if (and lay-ok is-w) (setq geo-wl (cons o geo-wl))))))
  ;; 图形优先级: (白色连续线+指定图层) -> (白色连续线+全部图层) -> (指定图层全部颜色) -> (全部图层全部颜色)
  (cond
    ((and *hb:flat-white-only* geo-wl) (setq geo-pick geo-wl))
    ((and *hb:flat-white-only* geo-wa)
      (setq geo-pick geo-wa *hb:flat-fallback* "白色切割线不在指定图层, 已按全部图层白色连续线复制"))
    (geo-l (setq geo-pick geo-l))
    (geo-a
      (setq geo-pick geo-a *hb:flat-fallback* (strcat "展开图不在图层 " *hb:flat-layers* ", 已按全部图层复制"))))
  ;; 1) 复制 1:1 激光切割几何到 *hb:flat-dest-layer* (默认 HB_FLAT_CUT) 并累计精确 1:1 净轮廓外框
  (foreach o geo-pick
    (setq cp (vl-catch-all-apply 'vla-Copy (list o)))
    (if (not (vl-catch-all-error-p cp))
      (progn
        (vl-catch-all-apply 'vla-Move (list cp src-pt dst-pt))
        (if (> (abs (- sc 1.0)) 0.001)
          (vl-catch-all-apply 'vla-ScaleEntity (list cp dst-pt (float sc))))
        (if *hb:flat-dest-layer*
          (vl-catch-all-apply 'vla-put-Layer (list cp *hb:flat-dest-layer*)))
        (if (setq ob (hb:bbox cp))
          (setq *hb:last-cut-box* (hb:box-union *hb:last-cut-box* ob)))
        (setq n (1+ n)))))
  ;; 2) 复制材质/厚度/数量文字到 *hb:flat-txt-layer* (默认 HB_FLAT_TXT), 与切割轮廓自动分图层
  (foreach o txt-m
    (setq cp (vl-catch-all-apply 'vla-Copy (list o)))
    (if (not (vl-catch-all-error-p cp))
      (progn
        (vl-catch-all-apply 'vla-Move (list cp src-pt dst-pt))
        (if (> (abs (- sc 1.0)) 0.001)
          (vl-catch-all-apply 'vla-ScaleEntity (list cp dst-pt (float sc))))
        (if txt-lay
          (vl-catch-all-apply 'vla-put-Layer (list cp txt-lay)))
        (setq n (1+ n)))))
  n)

;; ==================== BOM 解析与 CSV 导出 ====================
(defun hb:clean-thk (s / u p)
  (setq s (hb:trim s)
        u (strcase s))
  (cond
    ((and (>= (strlen u) 2) (= (substr u 1 1) "T")
          (setq p (vl-string-search "=" u)) (<= p 3))
      (hb:trim (substr s (+ p 2))))
    ((and (>= (strlen u) 2) (= (substr u 1 1) "T")
          (setq p (vl-string-search ":" u)) (<= p 3))
      (hb:trim (substr s (+ p 2))))
    (T s)))

(defun hb:parse-label (s / p1 p2 m t1 q)
  (if (and s (/= (setq s (hb:trim s)) ""))
    (if (setq p1 (vl-string-search "/" s))
      (progn
        (setq m (hb:trim (substr s 1 p1)))
        (if (setq p2 (vl-string-search "/" s (1+ p1)))
          (setq t1 (hb:clean-thk (substr s (+ p1 2) (- p2 p1 1)))
                q  (hb:trim (substr s (+ p2 2))))
          (setq t1 (hb:clean-thk (substr s (+ p1 2))) q ""))
        (list m t1 q))
      (list s "" ""))
    (list "" "" "")))

(defun hb:csv-esc (s / out i ch)
  (if (null s) (setq s ""))
  (if (or (vl-string-search "," s)
          (vl-string-search "\"" s)
          (vl-string-search "\n" s))
    (progn
      (setq out "\"" i 1)
      (repeat (strlen s)
        (setq ch (substr s i 1) i (1+ i))
        (setq out (strcat out (if (= ch "\"") "\"\"" ch))))
      (strcat out "\""))
    s))

(defun hb:write-bom (dir rows / path fh idx r)
  (setq path (strcat dir "HBDWG_BOM.csv")
        fh   (open path "w"))
  (if fh
    (progn
      (write-line "序号,文件名,材质,板厚,数量,展开宽(mm),展开高(mm),展开面积(m2),原图比例因子,材质行原文,状态备注" fh)
      (setq idx 0)
      (foreach r (reverse rows)
        (setq idx (1+ idx))
        (write-line
          (strcat (itoa idx) ","
                  (hb:csv-esc (nth 0 r)) ","
                  (hb:csv-esc (nth 1 r)) ","
                  (hb:csv-esc (nth 2 r)) ","
                  (hb:csv-esc (nth 3 r)) ","
                  (hb:csv-esc (nth 4 r)) ","
                  (hb:csv-esc (nth 5 r)) ","
                  (hb:csv-esc (nth 6 r)) ","
                  (hb:csv-esc (nth 7 r)) ","
                  (hb:csv-esc (nth 8 r)) ","
                  (hb:csv-esc (nth 9 r)))
          fh))
      (close fh)
      path)))

;; ==================== 行排版与视觉标记 ====================
;; item 字段:
;; 0:显示名  1:ref  2:tmp  3:bb(可见范围)  4:ay  5:lh  6:gap  7:fb  8:fp  9:g1
;; 10:lb    11:ltxt 12:lf  13:lf-src  14:sc-copy  15:init-warns
(defun hb:place-row (doc ms items y k / x up dn lh gp row-g1 yl it f ref tmp bb ay
                     w fb fp g1 lb ltxt lf lf-src sc cb fcx-rel hw left-over
                     right-ext dx dy res objs cnt warns fb-now w-str m lay-map
                     fw fh-val area-str parsed note-pt)
  ;; 先求整行统一的文字高度与展开图隔离带高度 row-g1:
  ;; 所有图框底边齐平在 yl, 所有展开图+材质行顶边统一齐平在 (yl - row-g1), 方便一拉全选!
  (setq up 0.0 dn 0.0 lh 1.0 gp 0.0 row-g1 0.0)
  (foreach it items
    (setq lh     (max lh (nth 5 it))
          gp     (max gp (nth 6 it))
          row-g1 (max row-g1 (nth 9 it))))
  (setq row-g1 (max row-g1 (* 1.2 lh)))
  (foreach it items
    (setq bb (nth 3 it) ay (nth 4 it)
          fb (nth 7 it) fp (nth 8 it) lb (nth 10 it)
          sc (nth 14 it)
          up (max up (- (nth 3 bb) ay))
          dn (max dn (- ay (nth 1 bb))
                  (if fp
                    (progn
                      (setq cb (hb:flat-comb fp lb))
                      (+ (- ay (nth 1 fb)) row-g1 (* sc (- (nth 3 cb) (nth 1 cb)))))
                    0.0))))
  (setq yl (- y (* 2.5 lh) up) x 0.0)
  (foreach it items
    (setq f      (nth 0 it)  ref    (nth 1 it)  tmp    (nth 2 it)
          bb     (nth 3 it)  ay     (nth 4 it)  fb     (nth 7 it)
          fp     (nth 8 it)  g1     (nth 9 it)  lb     (nth 10 it)
          ltxt   (nth 11 it) lf     (nth 12 it) lf-src (nth 13 it)
          sc     (nth 14 it) warns  (nth 15 it)
          w      (- (nth 2 bb) (nth 0 bb))
          *hb:last-cut-box* nil)
    ;; 计算本图展开图(含缩放)是否宽过图框, 防止与相邻图纸横向重叠
    (if fp
      (setq cb        (hb:flat-comb fp lb)
            fcx-rel   (- (/ (+ (nth 0 fb) (nth 2 fb)) 2.0) (nth 0 bb))
            hw        (* 0.5 sc (- (nth 2 cb) (nth 0 cb)))
            left-over (max 0.0 (- hw fcx-rel))
            right-ext (max w (* lh (strlen f)) (+ fcx-rel hw)))
      (setq left-over 0.0
            right-ext (max w (* lh (strlen f)))))
    (setq dx (+ x left-over (- (nth 0 bb)))
          dy (- yl ay))
    (vla-Move ref (vlax-3d-point '(0.0 0.0 0.0))
                  (vlax-3d-point (list dx dy 0.0)))
    (setq res (vl-catch-all-apply 'vla-Explode (list ref))
          objs nil)
    (if (vl-catch-all-error-p res)
      (setq warns (cons "无法分解, 标注与展开图未处理" warns))
      (progn
        (vla-Delete ref)
        (hb:unlock doc)
        (setq objs (vl-catch-all-apply
                     '(lambda ()
                        (vlax-safearray->list (vlax-variant-value res)))
                     nil))
        (if (or (null objs) (vl-catch-all-error-p objs))
          (setq objs nil warns (cons "分解后对象为空, 标注未处理" warns))
          (progn
            (hb:collect doc objs)
            (cond
              ((null *hb:dims*))
              (*hb:bend*  (hb:apply (* k (hb:median *hb:bend*))))
              (*hb:lbl-h* (hb:apply (* k (hb:median *hb:lbl-h*))))
              (*hb:all*
                (hb:apply (* k (hb:median *hb:all*)))
                (setq warns (cons "没找到折弯注释或材质行, 按图中常见字高" warns)))
              (T
                (setq warns (cons "没有可参照的文字, 标注未改" warns))))))))
    ;; 在 HB_PDF_FRAME 图层画出精确图框 (不打印, 每张图各自独立尺寸)
    (setq fb-now (list (+ (nth 0 fb) dx) (+ (nth 1 fb) dy)
                       (+ (nth 2 fb) dx) (+ (nth 3 fb) dy)))
    (if *hb:draw-pdf-frame*
      (hb:draw-rect ms fb-now "HB_PDF_FRAME" 256))
    ;; 复制展开图 (基于分解后的 objs, 免疫视口缩放)
    (if (and fp objs)
      (progn
        (setq lay-map (hb:layer-info doc)
              cnt     (hb:copy-flat objs fb fp lb dx dy row-g1 sc lay-map))
        (cond
          ((= cnt 0)
            (setq warns (cons "展开图区域里没有可复制的对象" warns)))
          (*hb:flat-fallback*
            (setq warns (cons *hb:flat-fallback* warns))))
        (if (and (> cnt 0) (> (abs (- sc 1.0)) 0.001) *hb:draw-warn*)
          (progn
            (setq note-pt (list (+ (nth 0 fb) dx) (- yl (* 0.6 row-g1)) 0.0))
            (hb:add-text ms
              (strcat "已自动还原 1:1 (x" (rtos sc 2 3) ")")
              note-pt (* 0.45 lh) "HB_WARN" 256)))))
    ;; 文件名标题 (与异常文字错开足够间距, 不重叠)
    (hb:add-text ms (hb:strip-ext f)
      (list (+ x left-over) (+ yl up (* 0.5 lh)) 0.0) lh nil nil)
    ;; 异常图纸在 HB_WARN (不打印洋红层) 上高亮框出并标注原因
    (setq warns (reverse warns))
    (if warns
      (progn
        (setq w-str "")
        (foreach m warns
          (setq *hb:msgs* (cons (strcat f "  (" m ")") *hb:msgs*)
                w-str (if (= w-str "") m (strcat w-str "; " m))))
        (if *hb:draw-warn*
          (progn
            (hb:draw-rect ms
              (list (- (nth 0 fb-now) (* 0.25 lh)) (- (nth 1 fb-now) (* 0.25 lh))
                    (+ (nth 2 fb-now) (* 0.25 lh)) (+ (nth 3 fb-now) (* 0.25 lh)))
              "HB_WARN" 256)
            (hb:add-text ms (strcat "[检查] " w-str)
              (list (+ x left-over) (+ yl up (* 2.0 lh)) 0.0)
              (* 0.75 lh) "HB_WARN" 256)))))
    ;; 记录 BOM 行 (优先直接采用已复制并还原为 1:1 的净切割轮廓实测外框 *hb:last-cut-box*)
    (setq parsed (hb:parse-label ltxt))
    (cond
      (*hb:last-cut-box*
        (setq fw       (max 0.0 (- (nth 2 *hb:last-cut-box*) (nth 0 *hb:last-cut-box*)))
              fh-val   (max 0.0 (- (nth 3 *hb:last-cut-box*) (nth 1 *hb:last-cut-box*)))
              area-str (rtos (/ (* fw fh-val) 1000000.0) 2 4)))
      (fp
        (setq fw       (* (max 0.0 (- (- (nth 2 fp) (nth 0 fp)) 1.0))
                          (if (= lf-src "near") lf 1.0))
              fh-val   (* (max 0.0 (- (- (nth 3 fp) (nth 1 fp)) 1.0))
                          (if (= lf-src "near") lf 1.0))
              area-str (rtos (/ (* fw fh-val) 1000000.0) 2 4)))
      (T
        (setq fw nil fh-val nil area-str "")))
    (setq *hb:bom*
      (cons (list f
                  (nth 0 parsed) (nth 1 parsed) (nth 2 parsed)
                  (if fw (rtos fw 2 1) "")
                  (if fh-val (rtos fh-val 2 1) "")
                  area-str
                  (if lf-src (rtos lf 2 3) "1")
                  (if ltxt ltxt "")
                  (if warns w-str "OK"))
            *hb:bom*))
    ;; 清理临时图块定义
    (vl-catch-all-apply
      '(lambda () (vla-Delete (vla-Item (vla-get-Blocks doc) (vl-filename-base tmp))))
      nil)
    (setq *hb:ok* (1+ *hb:ok*)
          x (+ x left-over right-ext (nth 6 it))))
  (- yl dn gp))

;; 计算现有模型空间 Y 范围 (用于追加模式)
(defun hb:existing-ybounds (ms / ymin ymax o b)
  (vlax-for o ms
    (if (setq b (hb:bbox o))
      (setq ymin (if ymin (min ymin (nth 1 b)) (nth 1 b))
            ymax (if ymax (max ymax (nth 3 b)) (nth 3 b)))))
  (if ymin (list ymin ymax)))

;; ==================== 命令 1: HBDWG 批量合并 ====================
(defun c:HBDWG (/ *error* doc ms file dir self recurse files k per flat-mode
                  scale-mode append-ans olds env cols names y ybd row i tmp stamp
                  ref bb-raw fr-info fb vis-bb bb w ht ay fl fp lb ltxt lf lf-src
                  sc-copy init-warns rel bom-path fpath lay-map v c m)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object))
        ms  (vla-get-ModelSpace doc)
        olds nil env nil)

  (defun *error* (msg)
    (foreach v olds (hb:setvar (car v) (cdr v)))
    (hb:restore-env doc env)
    (vla-EndUndoMark doc)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))

  (setq file nil y 0.0)
  (if (> (vla-get-Count ms) 0)
    (progn
      (initget "Yes No")
      (setq append-ans
        (cond ((getkword "\n当前图纸非空, 是否追加到现有图形下方? [Yes是/No否] <No>: "))
              ("No")))
      (if (= append-ans "Yes")
        (progn
          (if (setq ybd (hb:existing-ybounds ms))
            (setq y (- (car ybd) (max 50.0 (* 0.1 (- (cadr ybd) (car ybd)))))))
          (setq file (getfiled "选择要追加合并的文件夹里的任意一个DWG" "" "dwg" 0)))))
    (setq file (getfiled "选择要合并的文件夹里的任意一个DWG" "" "dwg" 0)))

  (if file
    (progn
      (setq dir  (strcat (vl-filename-directory file) "\\")
            self (strcase (strcat (getvar "DWGPREFIX") (getvar "DWGNAME"))))

      (initget "Yes No")
      (setq recurse
        (cond ((getkword (strcat "\n是否包含子文件夹中的 DWG [Yes是/No否] <" *hb:opt-recurse* ">: ")))
              (*hb:opt-recurse*)))
      (setq *hb:opt-recurse* recurse)

      (setq files (vl-remove-if
                    '(lambda (fp-item) (= (strcase fp-item) self))
                    (hb:list-dwgs dir (= recurse "Yes")))
            files (hb:sort-keep files 'hb:nat-less))

      (if (null files)
        (princ "\n该目录下没有可合并的 DWG 文件。")
        (progn
          (initget 6)
          (setq k (cond ((getreal (strcat "\n标注字高 = 折弯注释字高 x <" (rtos *hb:opt-k* 2 2) ">: ")))
                        (*hb:opt-k*)))
          (initget 6)
          (setq per (cond ((getint (strcat "\n每行放几张图 <" (itoa *hb:opt-per*) ">: ")))
                          (*hb:opt-per*)))
          (initget "Mat Text Geo None")
          (setq flat-mode
            (cond ((getkword (strcat "\n在图框下方复制展开图 [Mat白线+材质行/Text白线+全部文字/Geo仅白线/None不复制] <" *hb:opt-flat* ">: ")))
                  (*hb:opt-flat*)))
          (setq scale-mode *hb:opt-scale*)
          (if (/= flat-mode "None")
            (progn
              (initget "Yes No")
              (setq scale-mode
                (cond ((getkword (strcat "\n检测到非1:1展开图时是否自动还原为1:1 [Yes是/No否] <" *hb:opt-scale* ">: ")))
                      (*hb:opt-scale*)))))

          (setq *hb:opt-k*     k
                *hb:opt-per*   per
                *hb:opt-flat*  flat-mode
                *hb:opt-scale* scale-mode
                *hb:flat*      flat-mode)

          (vla-StartUndoMark doc)
          (setq env  (hb:save-env doc)
                olds (mapcar '(lambda (v) (cons v (getvar v)))
                             '("INSUNITS" "INSUNITSDEFSOURCE" "INSUNITSDEFTARGET")))
          (foreach v olds (hb:setvar (car v) 0))
          (hb:make-style doc)
          (setq cols (list (vla-get-Blocks doc)
                           (vla-get-TextStyles doc)
                           (vla-get-DimStyles doc)))
          (foreach c cols (hb:isolate c nil "BASE_"))

          (setq row nil i 0 *hb:ok* 0 *hb:msgs* nil *hb:bom* nil
                stamp (rtos (* 1e6 (- (getvar "CDATE") (fix (getvar "CDATE")))) 2 0))

          (foreach fpath files
            (setq i (1+ i)
                  rel (if (= (strcase (substr fpath 1 (strlen dir))) (strcase dir))
                        (substr fpath (1+ (strlen dir)))
                        (strcat (vl-filename-base fpath) ".dwg"))
                  tmp (strcat (getvar "TEMPPREFIX") "HB_" stamp "_" (itoa i) ".dwg")
                  ref nil
                  init-warns nil
                  names (mapcar 'hb:names cols))
            (princ (strcat "\n[" (itoa i) "/" (itoa (length files)) "] " rel))
            (if (findfile tmp) (vl-file-delete tmp))
            (if (vl-file-copy fpath tmp)
              (setq ref (vl-catch-all-apply 'vla-InsertBlock
                          (list ms (vlax-3d-point '(0 0 0)) tmp 1.0 1.0 1.0 0.0))))
            (if (findfile tmp) (vl-file-delete tmp))
            (cond
              ((or (null ref) (vl-catch-all-error-p ref))
                (setq *hb:msgs* (cons (strcat rel "  (无法插入)") *hb:msgs*)))
              ((null (setq bb-raw (hb:bbox ref)))
                (setq *hb:msgs* (cons (strcat rel "  (模型空间为空或无法计算范围)") *hb:msgs*))
                (vl-catch-all-apply 'vla-Delete (list ref)))
              (T
                ;; 马上把这个文件带来的图块/样式改成唯一名称, 避免被后面的文件覆盖
                (mapcar '(lambda (c old)
                           (hb:isolate c old (strcat "F" stamp "_" (itoa i) "_")))
                        cols names)
                (setq lay-map (hb:layer-info doc)
                      fr-info (hb:analyze-frame doc tmp lay-map)
                      fb      (car fr-info)
                      vis-bb  (cadr fr-info)
                      ;; 优先用真实可见范围 (摆脱关闭图层/Defpoints幽灵点污染), 若识别到图框则至少包含图框
                      bb      (cond
                                ((and fb vis-bb)
                                  ;; 如果 vis-bb 远大于 fb (面积>3倍, 说明框外有远处幽灵点), 直接以 fb 为排版基准
                                  (if (> (hb:box-area vis-bb) (* 3.0 (hb:box-area fb)))
                                    fb
                                    (hb:box-union fb vis-bb)))
                                (fb fb)
                                (vis-bb vis-bb)
                                (T bb-raw)))
                (if (null fb)
                  (setq fb bb
                        init-warns (cons "没识别到图框, 按可见外框对齐" init-warns)))
                (setq w  (- (nth 2 bb) (nth 0 bb))
                      ht (- (nth 3 bb) (nth 1 bb))
                      fl     (hb:flat-find doc tmp fb lay-map)
                      fp     (if (/= *hb:flat* "None") (nth 0 fl) nil)
                      lb     (if (/= *hb:flat* "None") (nth 1 fl) nil)
                      ltxt   (nth 2 fl)
                      lf     (nth 3 fl)
                      lf-src (nth 4 fl)
                      sc-copy 1.0)
                (if (and (/= *hb:flat* "None") (null fp))
                  (setq init-warns (cons "没找到展开图, 未复制" init-warns)))
                (if (and fp (> (abs (- lf 1.0)) 0.001))
                  (cond
                    ((= lf-src "near")
                      (if (= scale-mode "Yes")
                        (setq sc-copy lf
                              init-warns (cons (strcat "展开图非1:1, 已按比例因子 " (rtos lf 2 3) " 自动还原")
                                               init-warns))
                        (setq init-warns (cons (strcat "警告: 展开图非1:1 (标注比例因子=" (rtos lf 2 3) "), 未缩放")
                                               init-warns))))
                    ((= lf-src "all")
                      (setq init-warns (cons (strcat "展开图旁无标注, 但全图比例因子=" (rtos lf 2 3) ", 请核对展开图是否1:1")
                                             init-warns)))))
                ;; 固定: DWG 图框底边对齐同一基准线, 下方展开图+材质行统一顶端对齐
                (setq ay (nth 1 fb)
                      row (cons (list rel ref tmp bb ay
                                      (max 1.0 (* 0.02 (max w ht)))
                                      (* 0.1 (max w ht))
                                      fb fp
                                      (* 0.04 (max (- (nth 2 fb) (nth 0 fb))
                                                   (- (nth 3 fb) (nth 1 fb))))
                                      lb ltxt lf lf-src sc-copy init-warns)
                                row))
                (if (= (length row) per)
                  (setq y (hb:place-row doc ms (reverse row) y k) row nil)))))

          (if row (setq y (hb:place-row doc ms (reverse row) y k)))

          (foreach v olds (hb:setvar (car v) (cdr v)))
          (if (= append-ans "Yes") (hb:restore-env doc env))
          (vla-Regen doc 1)
          (vla-ZoomExtents (vlax-get-acad-object))
          (vla-EndUndoMark doc)

          (setq bom-path (if (and *hb:export-bom* *hb:bom*)
                           (hb:write-bom dir *hb:bom*)))

          (princ (strcat "\n完成: 合并 " (itoa *hb:ok*) " 个文件。"))
          (if bom-path
            (princ (strcat "\n已导出明细表: " bom-path)))
          (if *hb:msgs*
            (progn
              (princ "\n以下文件请检查 (已在 HB_WARN 图层用洋红色标出):")
              (foreach m (reverse *hb:msgs*) (princ (strcat "\n  " m)))))))))
  (princ))

;; ==================== 命令 2: HBPP 手动匹配标注字高 ====================
(defun c:HBPP (/ *error* doc env pick obj sc th ss i objs e)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object))
        env nil)
  (defun *error* (msg)
    (hb:restore-env doc env)
    (vla-EndUndoMark doc)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))
  (if (setq pick (nentsel "\n点一下作为参照的折弯注释 (文字/多行文字/多重引线): "))
    (progn
      (setq obj (vlax-ename->vla-object (car pick)) sc 1.0)
      (if (= (length pick) 4)
        (foreach e (cadddr pick)
          (setq sc (* sc (abs (cdr (assoc 41 (entget e))))))))
      (if (and (setq th (hb:text-h obj)) (> th 0))
        (progn
          (princ "\n框选这张图里要调整的标注: ")
          (if (setq ss (ssget '((0 . "DIMENSION,INSERT"))))
            (progn
              (repeat (setq i (sslength ss))
                (setq i (1- i)
                      objs (cons (vlax-ename->vla-object (ssname ss i)) objs)))
              (vla-StartUndoMark doc)
              (setq env (hb:save-env doc))
              (hb:make-style doc)
              (hb:unlock doc)
              (hb:collect doc objs)
              (hb:apply (* th sc))
              (hb:restore-env doc env)
              (vla-Regen doc 1)
              (vla-EndUndoMark doc)
              (princ (strcat "\n已调整 " (itoa (length *hb:dims*)) " 个标注 (字高=" (rtos (* th sc) 2 2) ")。")))))
        (princ "\n点到的不是文字对象。"))))
  (princ))

;; ==================== 命令 3: HBFLAT 手动提取展开图 ====================
(defun c:HBFLAT (/ *error* doc ms env sel p1 p2 fb ss i o et keep keep-geo keep-txt
                   raw-geo cirs dim-lfs def-sc sc ob cb g1 src-pt dst-pt cp n fmode
                   lay-map geo-types txt-lay)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object))
        ms  (vla-get-ModelSpace doc)
        env nil
        geo-types '("LINE" "ARC" "CIRCLE" "LWPOLYLINE" "POLYLINE" "SPLINE" "ELLIPSE"))
  (defun *error* (msg)
    (hb:restore-env doc env)
    (vla-EndUndoMark doc)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))

  (initget "P")
  (setq sel (entsel "\n点选图框对象 [或输入 P 两点框选图框]: "))
  (cond
    ((= sel "P")
      (if (and (setq p1 (getpoint "\n指定图框第一个角点: "))
               (setq p2 (getcorner p1 "\n指定图框对角点: ")))
        (setq fb (list (min (car p1) (car p2)) (min (cadr p1) (cadr p2))
                       (max (car p1) (car p2)) (max (cadr p1) (cadr p2))))))
    ((listp sel)
      (setq fb (hb:bbox (vlax-ename->vla-object (car sel))))))

  (if fb
    (progn
      (initget "Mat All")
      (setq fmode
        (cond ((getkword "\n提取内容 [Mat仅白线+材质行/All所选全部非标注对象] <Mat>: "))
              ("Mat")))
      (princ "\n框选要复制到图框下方的展开图 (尺寸标注会自动过滤, 并自动读取其比例): ")
      (if (setq ss (ssget))
        (progn
          (setq keep nil keep-geo nil keep-txt nil raw-geo nil dim-lfs nil
                lay-map (hb:layer-info doc)
                txt-lay (cond (*hb:flat-txt-layer*) (*hb:flat-dest-layer*)))
          (repeat (setq i (sslength ss))
            (setq i  (1- i)
                  o  (vlax-ename->vla-object (ssname ss i))
                  et (cdr (assoc 0 (entget (ssname ss i)))))
            (cond
              ((= et "DIMENSION")
                (setq sc (hb:get o "LinearScaleFactor"))
                (if (and (numberp sc) (> (abs sc) 0.0001))
                  (setq dim-lfs (cons (abs sc) dim-lfs))))
              ((= fmode "Mat")
                (cond
                  ((and (member et geo-types) (hb:white-cut-p o lay-map))
                    (setq raw-geo (cons o raw-geo)))
                  ((and (member et '("TEXT" "MTEXT" "MULTILEADER")) (hb:label-p o))
                    (setq keep-txt (cons o keep-txt)))))
              (T
                (if (member et geo-types)
                  (setq keep-geo (cons o keep-geo))
                  (setq keep-txt (cons o keep-txt))))))
          (if (= fmode "Mat")
            (progn
              (setq cirs (hb:collect-circles raw-geo))
              (foreach o (reverse raw-geo)
                (if (not (hb:centermark-line-p o cirs))
                  (setq keep-geo (cons o keep-geo))))))
          (setq keep (append keep-geo keep-txt))
          (if (null keep)
            (princ "\n选中的对象中没有符合条件的可复制内容。")
            (progn
              (setq def-sc (if dim-lfs (hb:median dim-lfs) 1.0))
              (initget 6)
              (setq sc (cond ((getreal (strcat "\n缩放倍率 (1.0=原样, 还原1:1) <" (rtos def-sc 2 3) ">: ")))
                             (def-sc)))
              (setq cb nil)
              (foreach o keep
                (if (setq ob (hb:bbox o))
                  (setq cb (hb:box-union cb ob))))
              (if cb
                (progn
                  (vla-StartUndoMark doc)
                  (setq env (hb:save-env doc))
                  (hb:unlock doc)
                  (if *hb:flat-dest-layer* (hb:ensure-layer doc *hb:flat-dest-layer* 7 T))
                  (if *hb:flat-txt-layer*  (hb:ensure-layer doc *hb:flat-txt-layer* 3 T))
                  (setq g1     (* 0.04 (max (- (nth 2 fb) (nth 0 fb)) (- (nth 3 fb) (nth 1 fb))))
                        src-pt (vlax-3d-point (list (/ (+ (nth 0 cb) (nth 2 cb)) 2.0) (nth 3 cb) 0.0))
                        dst-pt (vlax-3d-point (list (/ (+ (nth 0 fb) (nth 2 fb)) 2.0) (- (nth 1 fb) g1) 0.0))
                        n      0)
                  (foreach o keep-geo
                    (setq cp (vl-catch-all-apply 'vla-Copy (list o)))
                    (if (not (vl-catch-all-error-p cp))
                      (progn
                        (vl-catch-all-apply 'vla-Move (list cp src-pt dst-pt))
                        (if (> (abs (- sc 1.0)) 0.001)
                          (vl-catch-all-apply 'vla-ScaleEntity (list cp dst-pt (float sc))))
                        (if *hb:flat-dest-layer*
                          (vl-catch-all-apply 'vla-put-Layer (list cp *hb:flat-dest-layer*)))
                        (setq n (1+ n)))))
                  (foreach o keep-txt
                    (setq cp (vl-catch-all-apply 'vla-Copy (list o)))
                    (if (not (vl-catch-all-error-p cp))
                      (progn
                        (vl-catch-all-apply 'vla-Move (list cp src-pt dst-pt))
                        (if (> (abs (- sc 1.0)) 0.001)
                          (vl-catch-all-apply 'vla-ScaleEntity (list cp dst-pt (float sc))))
                        (if txt-lay
                          (vl-catch-all-apply 'vla-put-Layer (list cp txt-lay)))
                        (setq n (1+ n)))))
                  (hb:restore-env doc env)
                  (vla-EndUndoMark doc)
                  (princ (strcat "\n已复制 " (itoa n) " 个对象到图框下方 (缩放倍率=" (rtos sc 2 3) ")。")))
                (princ "\n无法计算所选对象的范围。")))))))
    (princ "\n未指定有效图框。"))
  (princ))

(princ "\nHBDWG v12 已加载: HBDWG 批量合并(图框底对齐+纯净1:1展开图分层顶对齐), HBPP 手动匹配字高, HBFLAT 手动提取展开图。")
(princ)
