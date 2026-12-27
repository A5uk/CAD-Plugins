;;; HBPDF.lsp  v9
;;; Command / 命令: HBPDF
;;; 自动识别模型空间里的图框, 免 Python 原生直出一份高清纯黑白 A4 多页 PDF (带真实零件名书签, 也支持逐页独立 PDF)。
;;; 适用: AutoCAD (自动优先使用 "AutoCAD PDF (High Quality Print).pc3", 回退 "DWG To PDF.pc3")
;;;
;;; v9 重点升级 (与 HBDWG v12 & SolidWorks 钣金插件 v3.7 协同升级):
;;;   1. 图框识别与手动收紧自动免疫下方 1:1 展开图图层 (HB_FLAT_CUT / HB_FLAT_TXT): 彻底杜绝宽高比接近图幅的
;;;      矩形平板 1:1 展开图在 Auto 模式下被误判成图框, 或在 Manual 模式下把框边拉到下方展开图。
;;;   2. 多页 PDF 自动生成真实零件名书签: 自动读取 HBDWG 写在每个图框左上方的零件名标题, 原生直出多页 PDF 时
;;;      每页书签显示为 "001_零件名" (代替原先笼统的 Page_001), 红框预览时同步列出每页对应的零件名。
;;;
;;; v8 重点升级 (针对 A4 纯黑白高清出图需求):
;;;   1. 默认锁定 A4 无边距满幅纸张 (ISO_full_bleed_A4, 硬件边距 0mm), 彻底解决按 1:20 等比例放大的
;;;      A4 图框在 Auto 模式下被误判成 A0 导致线条在全屏预览时被稀释发虚的问题; 仍支持切换其他图幅。
;;;   2. 强制纯黑白防发灰: 自动适配 CTB/STB (monochrome.ctb / monochrome.stb); 导出前自动扫描并临时将
;;;      图层、模型空间及图块内的 RGB 真彩色对象转为纯黑 (ACI 7), 导出后完整还原原色, 杜绝彩色/浅灰残留。
;;;   3. 高清矢量输出: 自动优先调用 2400 DPI 的 "AutoCAD PDF (High Quality Print).pc3",
;;;      DSD 矢量分辨率提至 2400 DPI, 强制关闭打印透明度防止位图光栅化, 默认最小线宽调优为 0.20mm (更适配 A4)。

(vl-load-com)

;; 会话内记住上次运行的参数
(if (null *hp:opt-out*)    (setq *hp:opt-out*    "Multi")) ; Multi=直出单个多页PDF, Split=逐页独立PDF
(if (null *hp:opt-paper*)  (setq *hp:opt-paper*  "A4"))    ; 默认锁定 A4 (可选 A4/A3/A2/A1/A0/Auto)
(if (null *hp:opt-margin*) (setq *hp:opt-margin* 1.0))     ; 留白比例(%), 1.0 ≈ A4四边约2.5mm均匀细白边, 0=完全满边
(if (null *hp:opt-lw*)     (setq *hp:opt-lw*     0.20))    ; 最小线宽(mm), A4幅面推荐 0.18~0.20
(if (null *hp:opt-merge*)  (setq *hp:opt-merge*  "Yes"))   ; Split模式下是否调用Python合并

;; ==================== 基础与几何工具 ====================
(defun hp:get (obj prop / r)
  (if (vlax-property-available-p obj prop)
    (progn
      (setq r (vl-catch-all-apply 'vlax-get-property (list obj prop)))
      (if (not (vl-catch-all-error-p r)) r))))

(defun hp:put (obj prop val)
  (if (vlax-property-available-p obj prop T)
    (vl-catch-all-apply 'vlax-put-property (list obj prop val))))

(defun hp:setvar (name val)
  (if (and (getvar name) (not (null val)))
    (vl-catch-all-apply 'setvar (list name val))))

;; 稳定排序 (O(N log N) 且保留重复值)
(defun hp:sort-keep (_hp_lst _hp_fn / _hp_i _hp_t _hp_x)
  (setq _hp_i 0)
  (foreach _hp_x _hp_lst
    (setq _hp_t (cons (cons _hp_i _hp_x) _hp_t)
          _hp_i (1+ _hp_i)))
  (mapcar 'cdr
    (vl-sort _hp_t
      '(lambda (_hp_a _hp_b)
         (cond
           ((apply _hp_fn (list (cdr _hp_a) (cdr _hp_b))) T)
           ((apply _hp_fn (list (cdr _hp_b) (cdr _hp_a))) nil)
           (T (< (car _hp_a) (car _hp_b))))))))

(defun hp:bbox (obj / mn mx)
  (if (not (vl-catch-all-error-p
             (vl-catch-all-apply 'vla-GetBoundingBox (list obj 'mn 'mx))))
    (progn
      (setq mn (vlax-safearray->list mn)
            mx (vlax-safearray->list mx))
      (list (car mn) (cadr mn) (car mx) (cadr mx)))))

(defun hp:box-area (b)
  (* (max 0.0 (- (nth 2 b) (nth 0 b))) (max 0.0 (- (nth 3 b) (nth 1 b)))))

(defun hp:inside (a b tol)
  (and (>= (nth 0 a) (- (nth 0 b) tol)) (>= (nth 1 a) (- (nth 1 b) tol))
       (<= (nth 2 a) (+ (nth 2 b) tol)) (<= (nth 3 a) (+ (nth 3 b) tol))))

;; 2D 仿射变换 (递归解析嵌套图块用)
(defun hp:mat-id () '(1.0 0.0 0.0 0.0 1.0 0.0))

(defun hp:mat-pt (m p / x y)
  (setq x (float (car p)) y (float (cadr p)))
  (list (+ (* (nth 0 m) x) (* (nth 1 m) y) (nth 2 m))
        (+ (* (nth 3 m) x) (* (nth 4 m) y) (nth 5 m))))

(defun hp:mat-mul (m1 m2)
  (list (+ (* (nth 0 m1) (nth 0 m2)) (* (nth 1 m1) (nth 3 m2)))
        (+ (* (nth 0 m1) (nth 1 m2)) (* (nth 1 m1) (nth 4 m2)))
        (+ (* (nth 0 m1) (nth 2 m2)) (* (nth 1 m1) (nth 5 m2)) (nth 2 m1))
        (+ (* (nth 3 m1) (nth 0 m2)) (* (nth 4 m1) (nth 3 m2)))
        (+ (* (nth 3 m1) (nth 1 m2)) (* (nth 4 m1) (nth 4 m2)))
        (+ (* (nth 3 m1) (nth 2 m2)) (* (nth 4 m1) (nth 5 m2)) (nth 5 m1))))

(defun hp:ins-mat (obj bd / ins sx sy rot org cs sn ox oy ix iy)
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

(defun hp:mat-box (m b / p1 p2 p3 p4 xs ys)
  (setq p1 (hp:mat-pt m (list (nth 0 b) (nth 1 b)))
        p2 (hp:mat-pt m (list (nth 2 b) (nth 1 b)))
        p3 (hp:mat-pt m (list (nth 2 b) (nth 3 b)))
        p4 (hp:mat-pt m (list (nth 0 b) (nth 3 b)))
        xs (list (car p1) (car p2) (car p3) (car p4))
        ys (list (cadr p1) (cadr p2) (cadr p3) (cadr p4)))
  (list (apply 'min xs) (apply 'min ys) (apply 'max xs) (apply 'max ys)))

;; 缓存有效可见图层 (跳过关闭、冻结、Defpoints、HB_WARN、HB_PDF_FRAME、HB_FLAT_CUT、HB_FLAT_TXT)
(defun hp:layer-vis-map (doc / res l nm vis)
  (vlax-for l (vla-get-Layers doc)
    (setq nm  (strcase (vla-get-Name l))
          vis (and (= (vla-get-LayerOn l) :vlax-true)
                   (= (vla-get-Freeze l) :vlax-false)
                   (/= nm "DEFPOINTS")
                   (not (wcmatch nm "HB_PDF_FRAME,HB_WARN,HB_FLAT_CUT,HB_FLAT_TXT"))))
    (setq res (cons (cons nm vis) res)))
  res)

(defun hp:vis-p (obj vis-map / lay p)
  (setq lay (hp:get obj "Layer")
        p   (if lay (assoc (strcase lay) vis-map)))
  (and (if p (cdr p) T)
       (/= (hp:get obj "Visible") :vlax-false)))

;; ==================== 通道 1: 直接读取 HBDWG 生成的 HB_PDF_FRAME ====================
(defun hp:pl-verts (en et / d pts v vd)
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

(defun hp:rect-from-pts (pts closed tol / i p q ok)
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

;; 读取模型空间 HB_PDF_FRAME 图层上的所有闭合矩形
(defun hp:from-hbdwg-layer (/ ss i e d fl pts r res)
  (if (setq ss (ssget "_X" '((0 . "LWPOLYLINE") (8 . "HB_PDF_FRAME") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i   (1- i)
            e   (ssname ss i)
            d   (entget e)
            fl  (cdr (assoc 70 d))
            pts (hp:pl-verts e "LWPOLYLINE"))
      (if (setq r (hp:rect-from-pts pts (and fl (= 1 (logand 1 fl))) 1.0))
        (if (and (> (- (nth 2 r) (nth 0 r)) 1.0)
                 (> (- (nth 3 r) (nth 1 r)) 1.0))
          (setq res (cons r res))))))
  (if res (hp:outermost res 0.5)))

;; ==================== 通道 2: 独立自动识别引擎 (适配混排大小图框 + 分区打断边线) ====================
(defun hp:ok (r minside rlo rhi / w h)
  (setq w (- (nth 2 r) (nth 0 r))
        h (- (nth 3 r) (nth 1 r)))
  (and (> w 0.0) (> h 0.0)
       (>= (min w h) minside)
       (<= rlo (/ (max w h) (min w h)) rhi)))

(defun hp:merge-spans (segs tol minlen / sorted res grp cur-c s g mcur)
  (if segs
    (progn
      (setq sorted (hp:sort-keep segs '(lambda (a b) (< (caddr a) (caddr b))))
            grp nil cur-c nil res nil)
      (foreach s sorted
        (if (and grp (<= (abs (- (caddr s) cur-c)) tol))
          (setq grp (cons s grp))
          (progn
            (if grp
              (progn
                (setq grp  (hp:sort-keep grp '(lambda (a b) (< (car a) (car b))))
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
          (setq grp  (hp:sort-keep grp '(lambda (a b) (< (car a) (car b))))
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

(defun hp:span-covers (vs xx ylo yhi tol)
  (vl-some
    '(lambda (v)
       (and (<= (abs (- (caddr v) xx)) tol)
            (<= (car v) (+ ylo tol))
            (>= (cadr v) (- yhi tol))))
    vs))

(defun hp:outermost (lst tol / res i j keep a b)
  (setq i 0)
  (foreach a lst
    (setq keep T j 0)
    (foreach b lst
      (if (and keep (/= i j) (hp:inside a b tol)
               (or (not (hp:inside b a tol)) (< j i)))
        (setq keep nil))
      (setq j (1+ j)))
    (if keep (setq res (cons a res)))
    (setq i (1+ i)))
  (reverse res))

(defun hp:count-inside (r pts tol / cnt p x1 y1 x2 y2)
  (setq cnt 0
        x1 (- (nth 0 r) tol) y1 (- (nth 1 r) tol)
        x2 (+ (nth 2 r) tol) y2 (+ (nth 3 r) tol))
  (foreach p pts
    (if (and (>= (car p) x1) (<= (car p) x2)
             (>= (cadr p) y1) (<= (cadr p) y2))
      (setq cnt (1+ cnt))))
  cnt)

(defun hp:collect-deep (doc objs vis-map mat depth anyblock / o en d et fl pts
                        tpts p q r b n i nm bd sub sub-m sub-o)
  (foreach o objs
    (setq r nil b nil)
    (if (hp:vis-p o vis-map)
      (progn
        (setq en (vlax-vla-object->ename o)
              d  (entget en)
              et (cdr (assoc 0 d)))
        (cond
          ((= et "LINE")
            (setq p (hp:mat-pt mat (cdr (assoc 10 d)))
                  q (hp:mat-pt mat (cdr (assoc 11 d))))
            (setq *hp:pts*  (cons (list (/ (+ (car p) (car q)) 2.0)
                                        (/ (+ (cadr p) (cadr q)) 2.0))
                                  *hp:pts*)
                  *hp:segs* (cons (list p q) *hp:segs*)))
          ((member et '("LWPOLYLINE" "POLYLINE"))
            (setq fl   (cdr (assoc 70 d))
                  pts  (hp:pl-verts en et)
                  tpts (mapcar '(lambda (pt) (hp:mat-pt mat pt)) pts))
            (if tpts
              (progn
                (setq b (hp:bbox o))
                (setq b (if b (hp:mat-box mat b)
                          (list (apply 'min (mapcar 'car tpts))
                                (apply 'min (mapcar 'cadr tpts))
                                (apply 'max (mapcar 'car tpts))
                                (apply 'max (mapcar 'cadr tpts)))))
                (setq *hp:pts* (cons (list (/ (+ (nth 0 b) (nth 2 b)) 2.0)
                                           (/ (+ (nth 1 b) (nth 3 b)) 2.0))
                                     *hp:pts*))
                (if (setq r (hp:rect-from-pts tpts (and fl (= 1 (logand 1 fl))) 1.0))
                  (setq *hp:cands* (cons r *hp:cands*)))
                (setq n (length tpts) i 0)
                (while (< i (1- n))
                  (setq *hp:segs* (cons (list (nth i tpts) (nth (1+ i) tpts)) *hp:segs*)
                        i (1+ i)))
                (if (and fl (= 1 (logand 1 fl)) (> n 2))
                  (setq *hp:segs* (cons (list (last tpts) (car tpts)) *hp:segs*))))))
          ((= et "INSERT")
            (setq nm (vla-get-Name o))
            (if (setq b (hp:bbox o))
              (progn
                (setq r (hp:mat-box mat b))
                (if (or anyblock
                        (wcmatch (strcase nm) "*图框*,*图幅*,*FRAME*,*BORDER*,*SHEET*,*FORMAT*,*A0*,*A1*,*A2*,*A3*,*A4*"))
                  (setq *hp:cands* (cons r *hp:cands*)))))
            (if (< depth 2)
              (vl-catch-all-apply
                '(lambda ()
                   (setq bd (vla-Item (vla-get-Blocks doc) nm)
                         sub nil)
                   (vlax-for sub-o bd (setq sub (cons sub-o sub)))
                   (if sub
                     (progn
                       (setq sub-m (hp:mat-mul mat (hp:ins-mat o bd)))
                       (hp:collect-deep doc sub vis-map sub-m (1+ depth) anyblock))))
                nil)
              (if r
                (setq *hp:pts* (cons (list (/ (+ (nth 0 r) (nth 2 r)) 2.0)
                                           (/ (+ (nth 1 r) (nth 3 r)) 2.0))
                                     *hp:pts*)))))
          (T
            (if (and (not (member et '("POINT" "XLINE" "RAY" "VIEWPORT")))
                     (setq b (hp:bbox o)))
              (progn
                (setq r (hp:mat-box mat b))
                (setq *hp:pts* (cons (list (/ (+ (nth 0 r) (nth 2 r)) 2.0)
                                           (/ (+ (nth 1 r) (nth 3 r)) 2.0))
                                     *hp:pts*))))))))))

(defun hp:auto (doc minside rlo rhi anyblock min-ents / ms vis-map objs o tol
                seg p q hs vs a b rest ylo yhi cands good r res)
  (setq ms      (vla-get-ModelSpace doc)
        vis-map (hp:layer-vis-map doc)
        objs    nil
        *hp:pts* nil *hp:segs* nil *hp:cands* nil)
  (vlax-for o ms (setq objs (cons o objs)))
  (hp:collect-deep doc objs vis-map (hp:mat-id) 0 anyblock)
  (setq tol 1.0 hs nil vs nil)
  (foreach seg *hp:segs*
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
  (setq hs    (hp:merge-spans hs tol minside)
        vs    (hp:merge-spans vs tol minside)
        cands *hp:cands*)
  (if hs
    (setq hs (hp:sort-keep hs '(lambda (u v) (< (car u) (car v))))))
  (while hs
    (setq a (car hs) rest (cdr hs))
    (while (and rest (<= (- (car (car rest)) (car a)) (* 2.0 tol)))
      (setq b (car rest) rest (cdr rest))
      (if (and (<= (abs (- (cadr a) (cadr b))) (* 2.0 tol))
               (>= (abs (- (caddr a) (caddr b))) minside))
        (progn
          (setq ylo (min (caddr a) (caddr b))
                yhi (max (caddr a) (caddr b))
                r   (list (car a) ylo (cadr a) yhi))
          (if (and (hp:ok r minside rlo rhi)
                   (hp:span-covers vs (car a)  ylo yhi (* 2.0 tol))
                   (hp:span-covers vs (cadr a) ylo yhi (* 2.0 tol)))
            (setq cands (cons r cands))))))
    (setq hs (cdr hs)))
  (setq good nil)
  (foreach r cands
    (if (hp:ok r minside rlo rhi)
      (if (or (<= min-ents 0)
              (>= (hp:count-inside r *hp:pts* 1.0) min-ents))
        (setq good (cons r good)))))
  (setq res (hp:outermost good 1.5))
  res)

;; ==================== 通道 3: 手动点框自动收紧 ====================
(defun hp:ent-bbox (e / d et pts)
  (setq d (entget e) et (cdr (assoc 0 d)))
  (cond
    ((= et "LINE")
      (setq pts (list (cdr (assoc 10 d)) (cdr (assoc 11 d)))))
    ((= et "LWPOLYLINE")
      (if (not (vl-some '(lambda (x) (and (= (car x) 42) (/= (cdr x) 0.0))) d))
        (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d))))))
  (if pts
    (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
          (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts)))
    (hp:bbox (vlax-ename->vla-object e))))

(defun hp:tighten (fr / ss i e lay b x1 y1 x2 y2 pad)
  (if (setq ss (ssget "_W" (list (nth 0 fr) (nth 1 fr)) (list (nth 2 fr) (nth 3 fr))
                      '((0 . "LINE,LWPOLYLINE,POLYLINE,INSERT"))))
    (progn
      (repeat (setq i (sslength ss))
        (setq i   (1- i)
              e   (ssname ss i)
              lay (strcase (cdr (assoc 8 (entget e)))))
        (if (not (wcmatch lay "HB_WARN,HB_PDF_FRAME,HB_FLAT_CUT,HB_FLAT_TXT,DEFPOINTS"))
          (if (setq b (hp:ent-bbox e))
            (setq x1 (if x1 (min x1 (nth 0 b)) (nth 0 b))
                  y1 (if y1 (min y1 (nth 1 b)) (nth 1 b))
                  x2 (if x2 (max x2 (nth 2 b)) (nth 2 b))
                  y2 (if y2 (max y2 (nth 3 b)) (nth 3 b))))))
      (if (and x1
               (>= (* (- x2 x1) (- y2 y1))
                   (* 0.45 (hp:box-area fr))))
        (progn
          (setq pad (* 0.002 (max (- x2 x1) (- y2 y1))))
          (list (- x1 pad) (- y1 pad) (+ x2 pad) (+ y2 pad)))
        fr))
    fr))

;; ==================== 混排大小图框页码排序 ====================
(defun hp:same-row-p (f ry1 ry2 / fy1 fy2 fh ov min-h)
  (setq fy1   (nth 1 f)
        fy2   (nth 3 f)
        fh    (max 1.0 (- fy2 fy1))
        min-h (min fh (max 1.0 (- ry2 ry1)))
        ov    (- (min fy2 ry2) (max fy1 ry1)))
  (>= ov (* 0.25 min-h)))

(defun hp:sort (fr / sorted rows f placed new-rows row rlist ry1 ry2 out)
  (setq sorted (hp:sort-keep fr
                 '(lambda (a b)
                    (if (> (abs (- (nth 3 a) (nth 3 b))) 1.0)
                      (> (nth 3 a) (nth 3 b))
                      (< (nth 0 a) (nth 0 b)))))
        rows nil)
  (foreach f sorted
    (setq placed nil new-rows nil)
    (foreach row rows
      (setq rlist (nth 0 row) ry1 (nth 1 row) ry2 (nth 2 row))
      (if (and (not placed) (hp:same-row-p f ry1 ry2))
        (setq new-rows (cons (list (cons f rlist)
                                   (min ry1 (nth 1 f))
                                   (max ry2 (nth 3 f)))
                             new-rows)
              placed T)
        (setq new-rows (cons row new-rows))))
    (if (not placed)
      (setq new-rows (cons (list (list f) (nth 1 f) (nth 3 f)) new-rows)))
    (setq rows (reverse new-rows)))
  (setq rows (hp:sort-keep rows '(lambda (r1 r2) (> (nth 2 r1) (nth 2 r2))))
        out nil)
  (foreach row rows
    (setq out (append out
                (hp:sort-keep (nth 0 row) '(lambda (a b) (< (nth 0 a) (nth 0 b)))))))
  out)

;; ==================== 诊断报告 ====================
(defun hp:count (etype / ss)
  (if (setq ss (ssget "_X" (list (cons 0 etype) (cons 410 "Model"))))
    (sslength ss)
    0))

(defun hp:report (/ ss i e d fl r lst n x)
  (princ "\n--- 诊断信息 ---")
  (princ (strcat "\n模型空间: 直线 " (itoa (hp:count "LINE"))
                 ", 多段线 " (itoa (hp:count "LWPOLYLINE"))
                 ", 旧式多段线 " (itoa (hp:count "POLYLINE"))
                 ", 图块 " (itoa (hp:count "INSERT"))
                 ", 文字 " (itoa (+ (hp:count "TEXT") (hp:count "MTEXT")))
                 ", 标注 " (itoa (hp:count "DIMENSION"))))
  (setq lst nil)
  (if (setq ss (ssget "_X" '((0 . "LWPOLYLINE") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i  (1- i)
            e  (ssname ss i)
            d  (entget e)
            fl (cdr (assoc 70 d)))
      (if (setq r (hp:rect-from-pts (hp:pl-verts e "LWPOLYLINE")
                                    (and fl (= 1 (logand 1 fl))) 1.0))
        (setq lst (cons (list (hp:box-area r)
                              (- (nth 2 r) (nth 0 r))
                              (- (nth 3 r) (nth 1 r)))
                        lst)))))
  (if lst
    (progn
      (setq lst (hp:sort-keep lst '(lambda (a b) (> (car a) (car b)))) n 0)
      (princ "\n最大的矩形多段线 (宽 x 高):")
      (foreach x lst
        (if (< n 5)
          (princ (strcat "\n  " (rtos (cadr x) 2 1) " x " (rtos (caddr x) 2 1))))
        (setq n (1+ n))))
    (princ "\n没有矩形多段线。")))

;; ==================== 高清 PDF 驱动与纯黑白环境准备 ====================
;; 自动优先挑选 2400 DPI 高清 PDF 驱动, 缺失时无缝回退 DWG To PDF.pc3
(defun hp:pick-pc3 (lay / devs best pat d)
  (vl-catch-all-apply 'vla-RefreshPlotDeviceInfo (list lay))
  (setq devs (vl-catch-all-apply
               '(lambda ()
                  (vlax-safearray->list
                    (vlax-variant-value (vla-GetPlotDeviceNames lay))))
               nil)
        best nil)
  (if (and devs (not (vl-catch-all-error-p devs)))
    (foreach pat '("AUTOCAD PDF (HIGH QUALITY PRINT).PC3"
                   "DWG TO PDF.PC3"
                   "AUTOCAD PDF (GENERAL DOCUMENTATION).PC3")
      (if (null best)
        (foreach d devs
          (if (and (null best) (= (strcase d) pat))
            (setq best d))))))
  (if best best "DWG To PDF.pc3"))

;; 选纸张: 最高优先级 ISO_full_bleed_A* (0mm 硬件边距), 彻底告别大白边
(defun hp:set-media (cfg w h paper-mode / sizes best bd n names pats pat found
                     first pw ph s nm)
  (if (= paper-mode "Auto")
    (progn
      (setq sizes '((0 1189.0 841.0) (1 841.0 594.0) (2 594.0 420.0)
                    (3 420.0 297.0) (4 297.0 210.0))
            bd 1e99 best 4)
      (foreach s sizes
        (setq n (abs (log (/ (max 1.0 (* w h)) (* (cadr s) (caddr s))))))
        (if (< n bd) (setq bd n best (car s)))))
    (setq best (atoi (substr paper-mode 2))))
  (setq names (vlax-safearray->list
                (vlax-variant-value (vla-GetCanonicalMediaNames cfg)))
        pats  (list (strcat "ISO_FULL_BLEED_A" (itoa best) "_(*")
                    (strcat "*FULL_BLEED*A" (itoa best) "*")
                    (strcat "ISO_EXPAND_A" (itoa best) "_(*")
                    (strcat "ISO_A" (itoa best) "_(*")
                    (strcat "*A" (itoa best) "_(*"))
        found nil first nil)
  (foreach pat pats
    (if (null found)
      (foreach nm names
        (if (and (null found) (wcmatch (strcase nm) pat))
          (progn
            (if (null first) (setq first nm))
            (vl-catch-all-apply 'vla-put-CanonicalMediaName (list cfg nm))
            (if (not (vl-catch-all-error-p
                       (vl-catch-all-apply 'vla-GetPaperSize (list cfg 'pw 'ph))))
              (if (eq (>= pw ph) (>= w h)) (setq found nm))))))))
  (cond
    (found (vla-put-CanonicalMediaName cfg found) (cons 0 found))
    (first (vla-put-CanonicalMediaName cfg first) (cons 1 first))
    (T (cons 0 ""))))

;; 给打印窗口加上极小均匀留白 (margin-pct = 1.0 表示长边的 1%)
(defun hp:pad-frame (fr margin-pct / w h pad)
  (setq w   (- (nth 2 fr) (nth 0 fr))
        h   (- (nth 3 fr) (nth 1 fr))
        pad (* (max w h) (/ (max 0.0 margin-pct) 100.0)))
  (list (- (nth 0 fr) pad) (- (nth 1 fr) pad)
        (+ (nth 2 fr) pad) (+ (nth 3 fr) pad)))

(defun hp:lwval (mm / best bd x)
  (setq bd 1e9 best 20)
  (foreach x '(0 5 9 13 15 18 20 25 30 35 40 50 53 60 70 80 90 100 106 120 140 158 200 211)
    (if (< (abs (- x (* mm 100.0))) bd)
      (setq bd (abs (- x (* mm 100.0))) best x)))
  best)

;; 若对象带 RGB 真彩色 (ColorMethod = 194, 会绕过 monochrome.ctb 导致发灰/彩色), 临时改为 ACI 7 纯黑
(defun hp:force-aci7 (obj / tc)
  (setq tc (hp:get obj "TrueColor"))
  (if (and tc (= (hp:get tc "ColorMethod") 194))
    (progn
      (vl-catch-all-apply 'vla-put-Color (list obj 7))
      (cons obj tc))))

;; 打印前准备: 临时解锁锁定图层 + 临时加粗过细线宽/LWDEFAULT + 临时消除 RGB 真彩色
;; 返回还原包: (线宽列表 原LWDEFAULT 原RGB列表 原锁定图层列表)
(defun hp:prep-bw (doc minlw / l lw old-def lw-lst tc-lst lock-lst pair ss i e o
                   blk nm en d)
  (setq old-def (getvar "LWDEFAULT"))
  (if (and (numberp old-def) (< old-def minlw))
    (vl-catch-all-apply 'setvar (list "LWDEFAULT" minlw))
    (setq old-def nil))
  ;; 1) 图层: 解锁、加粗过细线宽、清除图层 RGB 真彩色
  (vlax-for l (vla-get-Layers doc)
    (if (= (vla-get-Lock l) :vlax-true)
      (progn
        (setq lock-lst (cons l lock-lst))
        (vl-catch-all-apply 'vla-put-Lock (list l :vlax-false))))
    (setq lw (vla-get-Lineweight l))
    (if (and (>= lw 0) (< lw minlw))
      (progn
        (setq lw-lst (cons (cons l lw) lw-lst))
        (vl-catch-all-apply 'vla-put-Lineweight (list l minlw))))
    (if (setq pair (hp:force-aci7 l))
      (setq tc-lst (cons pair tc-lst))))
  ;; 2) 模型空间所有带 DXF 420 (RGB真彩色) 的实体 (C++级极速过滤)
  (setq ss (vl-catch-all-apply 'ssget (list "_X" '((-4 . ">=") (420 . 0) (410 . "Model")))))
  (if (and ss (not (vl-catch-all-error-p ss)))
    (repeat (setq i (sslength ss))
      (setq i (1- i)
            e (ssname ss i)
            o (vlax-ename->vla-object e))
      (if (setq pair (hp:force-aci7 o))
        (setq tc-lst (cons pair tc-lst)))))
  ;; 3) 块定义内部带 DXF 420 (RGB真彩色) 的实体 (跳过模型/图纸空间与外部参照)
  (vlax-for blk (vla-get-Blocks doc)
    (setq nm (strcase (vla-get-Name blk)))
    (if (and (= (vla-get-IsLayout blk) :vlax-false)
             (= (vla-get-IsXRef blk) :vlax-false)
             (not (wcmatch nm "*|*")))
      (vlax-for o blk
        (setq en (vl-catch-all-apply 'vlax-vla-object->ename (list o)))
        (if (and en (not (vl-catch-all-error-p en))
                 (setq d (entget en))
                 (assoc 420 d))
          (if (setq pair (hp:force-aci7 o))
            (setq tc-lst (cons pair tc-lst)))))))
  (list lw-lst old-def tc-lst lock-lst))

;; 完整还原: RGB真彩色 -> 图层线宽 -> LWDEFAULT -> 重新锁定原锁定图层
(defun hp:restore-bw (saved / p l)
  (if saved
    (progn
      (foreach p (nth 2 saved)
        (vl-catch-all-apply 'vla-put-TrueColor (list (car p) (cdr p))))
      (foreach p (nth 0 saved)
        (vl-catch-all-apply 'vla-put-Lineweight (list (car p) (cdr p))))
      (if (nth 1 saved)
        (vl-catch-all-apply 'setvar (list "LWDEFAULT" (nth 1 saved))))
      (foreach l (nth 3 saved)
        (vl-catch-all-apply 'vla-put-Lock (list l :vlax-true))))))

;; 把高清纯黑白打印参数 + 窗口应用到任意 PlotConfiguration 或 Layout
;; 返回 (成功与否 . 纸张名)
(defun hp:apply-cfg (cfg fr paper-mode margin-pct pc3 / pfr w h med rot mname
                     ctb ss ll ur pt)
  (setq pfr (hp:pad-frame fr margin-pct)
        w   (- (nth 2 pfr) (nth 0 pfr))
        h   (- (nth 3 pfr) (nth 1 pfr))
        ctb (if (= (getvar "PSTYLEMODE") 0) "monochrome.stb" "monochrome.ctb"))
  (vl-catch-all-apply 'vla-put-ConfigName (list cfg pc3))
  (vl-catch-all-apply 'vla-RefreshPlotDeviceInfo (list cfg))
  (vl-catch-all-apply 'vla-put-PaperUnits (list cfg 1))
  (setq med (vl-catch-all-apply 'hp:set-media (list cfg w h paper-mode)))
  (if (or (null med) (vl-catch-all-error-p med))
    (setq rot 0 mname "")
    (setq rot (car med) mname (cdr med)))
  (vl-catch-all-apply 'vla-put-PlotRotation (list cfg rot))
  (vl-catch-all-apply 'vla-put-StandardScale (list cfg 0))
  (vl-catch-all-apply 'vla-put-CenterPlot (list cfg :vlax-true))
  (vl-catch-all-apply 'vla-put-PlotWithLineweights (list cfg :vlax-true))
  (vl-catch-all-apply 'vla-put-PlotWithPlotStyles (list cfg :vlax-true))
  ;; 强制关闭打印透明度, 防止 PDF 被光栅化变糊
  (hp:put cfg "PlotTransparency" :vlax-false)
  (vl-catch-all-apply 'vla-put-StyleSheet (list cfg ctb))
  (setq ss (vl-catch-all-apply 'vla-get-StyleSheet (list cfg)))
  (if (not (and (= (type ss) 'STR) (= (strcase ss) (strcase ctb))))
    (setq *hp:ctb-bad* T))
  (setq ll (vlax-make-safearray vlax-vbDouble '(0 . 1))
        ur (vlax-make-safearray vlax-vbDouble '(0 . 1)))
  (vlax-safearray-fill ll (list (float (nth 0 pfr)) (float (nth 1 pfr))))
  (vlax-safearray-fill ur (list (float (nth 2 pfr)) (float (nth 3 pfr))))
  (vl-catch-all-apply 'vla-SetWindowToPlot (list cfg ll ur))
  (vl-catch-all-apply 'vla-put-PlotType (list cfg 4))
  (vl-catch-all-apply 'vla-SetWindowToPlot (list cfg ll ur))
  (vl-catch-all-apply 'vla-put-PlotType (list cfg 4))
  (setq pt (vl-catch-all-apply 'vla-get-PlotType (list cfg)))
  (cons (equal pt 4) mname))

;; 逐页模式: 把一个图框打印成一页 PDF
(defun hp:plot-one (lay plt fr file paper-mode margin-pct pc3 / r)
  (if (findfile file) (vl-file-delete file))
  (setq r (hp:apply-cfg lay fr paper-mode margin-pct pc3))
  (if (car r)
    (progn
      (vl-catch-all-apply 'vla-PlotToFile (list plt file pc3))
      (if (findfile file) (cdr r)))))

(defun hp:pad (n)
  (strcat (if (< n 100) "0" "") (if (< n 10) "0" "") (itoa n)))

;; 清洗 DSD 书签名禁用字符, 保留中英文、数字与常见连字符
(defun hp:clean-bm (s / i n ch code out)
  (if (null s) ""
    (progn
      (setq s   (vl-string-trim " \t\r\n" s)
            n   (strlen s)
            i   1
            out "")
      (while (and (<= i n) (< (strlen out) 48))
        (setq ch   (substr s i 1)
              code (ascii ch)
              i    (1+ i))
        (if (or (< code 32)
                (vl-string-search ch "[]=/\\:*?\"<>|;,"))
          (setq out (strcat out "_"))
          (setq out (strcat out ch))))
      (vl-string-trim " _" out))))

;; 读取 HBDWG 放在图框正上方的零件文件名 (跳过 HB_WARN 等辅助层)
(defun hp:frame-title (f / fh ss i e d lay o s b dy best-dy best-s)
  (setq fh      (max 1.0 (- (nth 3 f) (nth 1 f)))
        best-dy 1e99
        best-s  nil)
  (if (setq ss (vl-catch-all-apply 'ssget
                 (list "_C"
                       (list (nth 0 f) (+ (nth 3 f) (* 0.002 fh)))
                       (list (nth 2 f) (+ (nth 3 f) (* 0.16 fh)))
                       '((0 . "TEXT") (410 . "Model")))))
    (if (and ss (not (vl-catch-all-error-p ss)))
      (repeat (setq i (sslength ss))
        (setq i   (1- i)
              e   (ssname ss i)
              d   (entget e)
              lay (strcase (cdr (assoc 8 d))))
        (if (not (wcmatch lay "HB_WARN,HB_PDF_FRAME,HB_FLAT_CUT,HB_FLAT_TXT,DEFPOINTS"))
          (progn
            (setq o (vlax-ename->vla-object e)
                  s (hp:get o "TextString")
                  b (hp:bbox o))
            (if (and s b
                     (>= (nth 1 b) (- (nth 3 f) (* 0.01 fh)))
                     (/= (setq s (hp:clean-bm s)) ""))
              (progn
                (setq dy (abs (- (nth 1 b) (nth 3 f))))
                (if (< dy best-dy)
                  (setq best-dy dy best-s s)))))))))
  best-s)

;; ==================== 免 Python 原生直出单个多页 PDF (-PUBLISH + DSD) ====================
(defun hp:clean-temp-pcs (doc / pcs lst o)
  (setq pcs (vla-get-PlotConfigurations doc)
        lst nil)
  (vlax-for o pcs
    (if (wcmatch (strcase (vla-get-Name o)) "HB_PS_*")
      (setq lst (cons o lst))))
  (foreach o lst
    (vl-catch-all-apply 'vla-Delete (list o))))

;; 写出 AutoCAD 官方 DSD 文件 (Type=6 = Multi-sheet PDF, 2400 DPI 矢量分辨率, 支持零件名书签)
;; setups 元素为 (setup-name . bookmark-sheet-name)
(defun hp:write-dsd (dsd-path dwg-path setups out-pdf out-dir / fh item nm bm)
  (if (setq fh (open dsd-path "w"))
    (progn
      (write-line "[DWF6Version]" fh)
      (write-line "Ver=1" fh)
      (write-line "[DWF6MinorVersion]" fh)
      (write-line "MinorVer=1" fh)
      (foreach item setups
        (setq nm (car item)
              bm (cdr item))
        (write-line (strcat "[DWF6Sheet:" bm "]") fh)
        (write-line (strcat "DWG=" dwg-path) fh)
        (write-line "Layout=Model" fh)
        (write-line (strcat "Setup=" nm) fh)
        (write-line (strcat "OriginalSheetPath=" dwg-path) fh)
        (write-line "Has Plot Port=0" fh)
        (write-line "Has3DDWF=0" fh))
      (write-line "[Target]" fh)
      (write-line "Type=6" fh)
      (write-line (strcat "DWF=" out-pdf) fh)
      (write-line (strcat "OUT=" out-dir) fh)
      (write-line "PWD=" fh)
      (write-line "[PdfOptions]" fh)
      (write-line "IncludeHyperlinks=TRUE" fh)
      (write-line "CreateBookmarks=TRUE" fh)
      (write-line "CaptureFontsInDrawing=TRUE" fh)
      (write-line "ConvertTextToGeometry=FALSE" fh)
      (write-line "VectorResolution=2400" fh)
      (write-line "RasterResolution=400" fh)
      (write-line "[AutoCAD Block Data]" fh)
      (write-line "IncludeBlockInfo=0" fh)
      (write-line "BlockTmplFilePath=" fh)
      (write-line "[SheetSet Properties]" fh)
      (write-line "IsSheetSet=FALSE" fh)
      (write-line "IsHomogeneous=FALSE" fh)
      (write-line "SheetSet Name=" fh)
      (write-line "NoOfCopies=1" fh)
      (write-line "PlotStampOn=FALSE" fh)
      (write-line "ViewFile=FALSE" fh)
      (write-line "JobID=0" fh)
      (write-line "SelectionSetName=" fh)
      (write-line "AcadProfile=<<Unnamed Profile>>" fh)
      (write-line "CategoryName=" fh)
      (write-line "LogFilePath=" fh)
      (write-line "IncludeLayer=FALSE" fh)
      (write-line "LineMerge=FALSE" fh)
      (write-line "CurrentPrecision=" fh)
      (write-line "PromptForDwfName=FALSE" fh)
      (write-line "PwdProtectPublishedDWF=FALSE" fh)
      (write-line "PromptForPwd=FALSE" fh)
      (write-line "RepublishingMarkups=FALSE" fh)
      (write-line "PublishSheetSetMetadata=FALSE" fh)
      (write-line "PublishSheetMetadata=FALSE" fh)
      (write-line "3DDWFOptions=0 1" fh)
      (close fh)
      T)))

;; 执行原生 -PUBLISH 直出多页 PDF; 成功返回 out-pdf 路径, 失败返回 nil
(defun hp:publish-multi (doc fr out-pdf paper-mode margin-pct pc3 / dwg-path pcs
                         i f nm title bm pc r setups dsd-path out-dir old-fd old-col old-cmd ok)
  (setq dwg-path (vla-get-FullName doc)
        pcs      (vla-get-PlotConfigurations doc)
        out-dir  (vl-filename-directory out-pdf)
        dsd-path (strcat (getvar "TEMPPREFIX") "HBPDF_temp.dsd")
        setups   nil
        ok       nil)
  (if (and dwg-path (/= dwg-path "") (findfile dwg-path))
    (progn
      (hp:clean-temp-pcs doc)
      (if (findfile out-pdf) (vl-file-delete out-pdf))
      (setq i 0)
      (foreach f fr
        (setq i     (1+ i)
              nm    (strcat "HB_PS_" (hp:pad i))
              title (hp:frame-title f)
              bm    (if title (strcat (hp:pad i) "_" title) (strcat "Page_" (hp:pad i)))
              pc    (vl-catch-all-apply 'vla-add (list pcs nm :vlax-true)))
        (if (not (vl-catch-all-error-p pc))
          (progn
            (setq r (hp:apply-cfg pc f paper-mode margin-pct pc3))
            (if (car r)
              (progn
                (setq setups (cons (cons nm bm) setups))
                (if (= i 1)
                  (princ (strcat "\n驱动: " pc3 " | 纸张: " (cdr r)))))))))
      (setq setups (reverse setups))
      (if (= (length setups) (length fr))
        (if (hp:write-dsd dsd-path dwg-path setups out-pdf out-dir)
          (progn
            (setq old-fd  (getvar "FILEDIA")
                  old-col (getvar "PUBLISHCOLLATE")
                  old-cmd (getvar "CMDDIA"))
            (hp:setvar "FILEDIA" 0)
            (hp:setvar "PUBLISHCOLLATE" 1)
            (hp:setvar "CMDDIA" 0)
            (princ (strcat "\n正在通过 AutoCAD 原生发布直出 " (itoa (length fr)) " 页纯黑白高清 PDF ..."))
            (vl-catch-all-apply '(lambda () (command "_.-PUBLISH" dsd-path)) nil)
            (hp:setvar "FILEDIA" old-fd)
            (hp:setvar "PUBLISHCOLLATE" old-col)
            (hp:setvar "CMDDIA" old-cmd)
            (if (findfile dsd-path) (vl-file-delete dsd-path))
            (if (findfile out-pdf) (setq ok out-pdf)))))
      (hp:clean-temp-pcs doc)))
  ok)

;; ==================== 逐页模式辅助 (备份方案) ====================
(defun hp:clean-old-pdfs (dir / f)
  (foreach f (vl-directory-files dir "*.pdf" 1)
    (if (wcmatch (strcase f) "###.PDF")
      (vl-file-delete (strcat dir f)))))

(defun hp:write-merge (dir / f s)
  (if (setq f (open (strcat dir "merge_pdf.py") "w"))
    (progn
      (foreach s '("# -*- coding: utf-8 -*-"
                   "import glob, os, sys"
                   "d = os.path.dirname(os.path.abspath(__file__))"
                   "out = os.path.join(d, \"merged.pdf\")"
                   "files = sorted(glob.glob(os.path.join(d, \"[0-9][0-9][0-9].pdf\")))"
                   "if not files:"
                   "    print(\"No numbered PDF files found in:\", d)"
                   "    sys.exit(1)"
                   "def merge_pdfs(src_files, dst_path):"
                   "    try:"
                   "        from pypdf import PdfWriter"
                   "        w = PdfWriter()"
                   "        for p in src_files: w.append(p)"
                   "        w.write(dst_path); w.close(); return \"pypdf\""
                   "    except ImportError: pass"
                   "    try:"
                   "        from PyPDF2 import PdfMerger"
                   "        m = PdfMerger()"
                   "        for p in src_files: m.append(p)"
                   "        m.write(dst_path); m.close(); return \"PyPDF2\""
                   "    except ImportError: pass"
                   "    try:"
                   "        import fitz"
                   "        doc = fitz.open()"
                   "        for p in src_files:"
                   "            with fitz.open(p) as src: doc.insert_pdf(src)"
                   "        doc.save(dst_path); doc.close(); return \"PyMuPDF\""
                   "    except ImportError: pass"
                   "    return None"
                   "engine = merge_pdfs(files, out)"
                   "if not engine:"
                   "    print(\"Missing PDF library. Please run: pip install pypdf\")"
                   "    sys.exit(2)"
                   "print(f\"Merged {len(files)} pages -> {out} ({engine})\")")
        (write-line s f))
      (close f))))

(defun hp:pick-out-dir (/ pick base)
  (if (= (getvar "DWGTITLED") 1)
    (strcat (getvar "DWGPREFIX") "PDF_out\\")
    (progn
      (princ "\n当前图纸尚未保存, 请选择 PDF 输出位置 ...")
      (if (setq pick (getfiled "选择 PDF 输出目录 (直接点保存即可)" "merged" "pdf" 1))
        (progn
          (setq base (vl-filename-directory pick))
          (if (/= (substr base (strlen base)) "\\") (setq base (strcat base "\\")))
          (strcat base "PDF_out\\"))))))

;; ==================== 主命令: HBPDF ====================
(defun c:HBPDF (/ *error* doc acad lay plt pc3 hb-fr mode p1 p2 i fr n dir ok bad
                  file bg fd col cmd k f ft out-mode paper margin-in lw-in lw
                  bwsave m-ans dir-clean save-dwg out-pdf pub-res mname rgb-cnt)
  (setq acad   (vlax-get-acad-object)
        doc    (vla-get-ActiveDocument acad)
        bg     (getvar "BACKGROUNDPLOT")
        fd     (getvar "FILEDIA")
        col    (getvar "PUBLISHCOLLATE")
        cmd    (getvar "CMDDIA")
        bwsave nil
        fr     nil)
  (defun *error* (msg)
    (redraw)
    (hp:clean-temp-pcs doc)
    (hp:restore-bw bwsave)
    (hp:setvar "BACKGROUNDPLOT" bg)
    (hp:setvar "FILEDIA" fd)
    (hp:setvar "PUBLISHCOLLATE" col)
    (hp:setvar "CMDDIA" cmd)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))

  (setvar "TILEMODE" 1)

  ;; 1) 优先检查 HBDWG v9 留下的 HB_PDF_FRAME 图层
  (setq hb-fr (hp:from-hbdwg-layer))
  (if hb-fr
    (progn
      (initget "Use Auto Manual")
      (setq mode
        (cond
          ((getkword (strcat "\n检测到 HB_PDF_FRAME 图层有 " (itoa (length hb-fr))
                             " 个精确图框 [Use直接用/Auto自动识别/Manual手动点框] <Use>: ")))
          ("Use")))
      (if (= mode "Use") (setq fr hb-fr)))
    (setq mode "Ask"))

  ;; 2) 手动指定图框模式
  (if (or (= mode "Manual") (= mode "Ask"))
    (progn
      (while (setq p1 (getpoint
                        (cond
                          (fr "\n下一个图框的第一个角点 (回车结束): ")
                          ((= mode "Manual") "\n手动指定图框: 第一个角点 (回车结束): ")
                          (T "\n手动指定图框: 第一个角点 (直接回车=自动识别): "))))
        (if (setq p2 (getcorner p1 "\n对角点: "))
          (setq fr (cons (list (min (car p1) (car p2)) (min (cadr p1) (cadr p2))
                               (max (car p1) (car p2)) (max (cadr p1) (cadr p2)))
                         fr))))
      (if fr
        (progn
          (princ "\n正在把手动框收紧到图框边缘 ...")
          (setq fr (mapcar 'hp:tighten fr))))))

  ;; 3) 独立自动识别模式
  (if (and (null fr) (/= mode "Manual"))
    (progn
      (princ "\n正在自动识别图框 (支持不同大小图框及分区打断边线) ...")
      (setq fr (hp:auto doc 50.0 1.15 2.1 nil 10))
      (if (null fr)
        (progn
          (princ "\n按标准条件没找到, 放宽条件再找一次 ...")
          (setq fr (hp:auto doc 20.0 1.05 2.8 T 4))
          (if fr (princ "\n(用的是放宽后的条件, 请仔细看红框对不对)"))))))

  (if (null fr)
    (progn
      (princ "\n没有识别到图框。可重新运行选择 Manual 手动点两个对角点。")
      (hp:report))
    (progn
      (setq fr (hp:sort fr)
            n  (length fr))
      (vla-ZoomExtents acad)
      (setq i 0)
      (princ (strcat "\n识别到 " (itoa n) " 个图框 (红框预览):"))
      (foreach f fr
        (setq i  (1+ i)
              ft (hp:frame-title f))
        (grdraw (list (nth 0 f) (nth 1 f)) (list (nth 2 f) (nth 1 f)) 1)
        (grdraw (list (nth 2 f) (nth 1 f)) (list (nth 2 f) (nth 3 f)) 1)
        (grdraw (list (nth 2 f) (nth 3 f)) (list (nth 0 f) (nth 3 f)) 1)
        (grdraw (list (nth 0 f) (nth 3 f)) (list (nth 0 f) (nth 1 f)) 1)
        (princ (strcat "\n  [" (hp:pad i) "] "
                       (rtos (- (nth 2 f) (nth 0 f)) 2 1) " x "
                       (rtos (- (nth 3 f) (nth 1 f)) 2 1)
                       (if ft (strcat "  (" ft ")") ""))))
      (initget "Yes No")
      (setq k (cond ((getkword "\n红框是否准确, 开始导出纯黑白 PDF? [Yes是/No否] <Yes>: ")) ("Yes")))
      (redraw)
      (if (/= k "No")
        (progn
          (initget "Multi Split")
          (setq out-mode
            (cond ((getkword (strcat "\n输出方式 [Multi原生直出多页PDF(免Python)/Split逐页独立PDF] <" *hp:opt-out* ">: ")))
                  (*hp:opt-out*)))
          (initget "A4 A3 A2 A1 A0 Auto")
          (setq paper
            (cond ((getkword (strcat "\n纸张大小(无边距满幅) [A4/A3/A2/A1/A0/Auto自动] <" *hp:opt-paper* ">: ")))
                  (*hp:opt-paper*)))
          (initget 4)
          (setq margin-in
            (cond ((getreal (strcat "\n四边留白比例(%) (0=完全满边, 1=约2.5mm窄白边) <" (rtos *hp:opt-margin* 2 1) ">: ")))
                  (*hp:opt-margin*)))
          (initget 6)
          (setq lw-in
            (cond ((getreal (strcat "\n最小线宽 (mm) <" (rtos *hp:opt-lw* 2 2) ">: ")))
                  (*hp:opt-lw*)))

          (setq *hp:opt-out*    out-mode
                *hp:opt-paper*  paper
                *hp:opt-margin* margin-in
                *hp:opt-lw*     lw-in
                lw              (hp:lwval lw-in))

          ;; 若选 Multi 原生直出且图纸尚未保存, 提示先保存一次 DWG
          (if (and (= out-mode "Multi") (= (getvar "DWGTITLED") 0))
            (progn
              (princ "\n原生直出多页 PDF 需要先保存一次当前图纸 ...")
              (if (setq save-dwg (getfiled "先保存当前合并图纸 (随后自动直出多页PDF)" "merged" "dwg" 1))
                (vl-catch-all-apply 'vla-SaveAs (list doc save-dwg))
                (progn
                  (princ "\n未保存图纸, 自动切换为逐页导出模式。")
                  (setq out-mode "Split")))))

          (if (setq dir (hp:pick-out-dir))
            (progn
              (vl-mkdir (substr dir 1 (1- (strlen dir))))
              (hp:setvar "BACKGROUNDPLOT" 0)
              (setq lay     (vla-get-ActiveLayout doc)
                    plt     (vla-get-Plot doc)
                    pc3     (hp:pick-pc3 lay)
                    bwsave  (hp:prep-bw doc lw)
                    rgb-cnt (length (nth 2 bwsave))
                    *hp:ctb-bad* nil
                    pub-res nil)
              (if (> rgb-cnt 0)
                (princ (strcat "\n已临时将 " (itoa rgb-cnt) " 处 RGB 真彩色转为纯黑 (导出后自动还原)。")))

              ;; 方案 A: AutoCAD 原生直出单个多页 PDF (免 Python)
              (if (= out-mode "Multi")
                (progn
                  (setq out-pdf (strcat dir
                                  (if (= (getvar "DWGTITLED") 1)
                                    (strcat (vl-filename-base (getvar "DWGNAME")) ".pdf")
                                    "merged.pdf"))
                        pub-res (hp:publish-multi doc fr out-pdf paper margin-in pc3))
                  (if pub-res
                    (progn
                      (hp:restore-bw bwsave)
                      (setq bwsave nil)
                      (hp:setvar "BACKGROUNDPLOT" bg)
                      (princ (strcat "\n完成! 已直出 " (itoa n) " 页纯黑白高清 " paper " PDF: " pub-res))
                      (if *hp:ctb-bad*
                        (princ "\n注意: 黑白打印样式 monochrome 没有生效, 请检查打印样式表目录。"))
                      (startapp "explorer.exe" (strcat "/select,\"" pub-res "\"")))
                    (progn
                      (princ "\n原生直出未生成文件 (可能当前 CAD 版本不支持 -PUBLISH), 自动切换为逐页导出 ...")
                      (setq out-mode "Split")))))

              ;; 方案 B: 逐页独立 PDF (或原生直出失败时的自动兜底)
              (if (= out-mode "Split")
                (progn
                  (hp:clean-old-pdfs dir)
                  (setq i 0 ok 0 bad nil)
                  (foreach f fr
                    (setq i (1+ i) file (strcat dir (hp:pad i) ".pdf"))
                    (princ (strcat "\n[" (itoa i) "/" (itoa n) "] " (hp:pad i) ".pdf"))
                    (if (setq mname (hp:plot-one lay plt f file paper margin-in pc3))
                      (progn
                        (setq ok (1+ ok))
                        (if (= i 1) (princ (strcat "  (" pc3 " | " mname ")"))))
                      (setq bad (cons i bad))))
                  (hp:restore-bw bwsave)
                  (setq bwsave nil)
                  (hp:setvar "BACKGROUNDPLOT" bg)
                  (hp:write-merge dir)
                  (princ (strcat "\n完成: 导出 " (itoa ok) "/" (itoa n) " 页, 保存在 " dir))
                  (if *hp:ctb-bad*
                    (princ "\n注意: 黑白打印样式 monochrome 没有生效, 请检查打印样式表目录。"))
                  (if bad
                    (princ (strcat "\n这些序号导出失败: "
                                   (apply 'strcat
                                          (mapcar '(lambda (x) (strcat (itoa x) " "))
                                                  (reverse bad))))))
                  (if (> ok 0)
                    (progn
                      (initget "Yes No")
                      (setq m-ans
                        (cond ((getkword (strcat "\n是否立即合并为 merged.pdf 并打开输出文件夹? [Yes是/No否] <" *hp:opt-merge* ">: ")))
                              (*hp:opt-merge*)))
                      (setq *hp:opt-merge* m-ans)
                      (if (= m-ans "Yes")
                        (progn
                          (setq dir-clean (substr dir 1 (1- (strlen dir))))
                          (startapp "cmd.exe"
                            (strcat "/c python \"" dir "merge_pdf.py\" & if errorlevel 1 pause"))
                          (startapp "explorer.exe" (strcat "\"" dir-clean "\"")))))))))
            (princ "\n已取消导出。"))))))
  (princ))

(princ "\nHBPDF v9 已加载 (默认高清纯黑白 A4 无边距 + 零件名书签 + 免Python原生直出多页PDF), 输入 HBPDF 运行。")
(princ)
