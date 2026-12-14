;;; HBPDF.lsp v5   命令: HBPDF
;;; 自动识别模型空间里的图框, 每个图框导出一页 PDF (001.pdf, 002.pdf ...),
;;; 并在输出文件夹里生成 merge_pdf.py, 用来把它们合并成一个 merged.pdf
;;; 适用: AutoCAD (需要 "DWG To PDF.pc3" 打印机)

(vl-load-com)

;; 识别条件 (每一轮识别前设置)
(setq *hp:minside* 100.0   ; 图框短边至少多长
      *hp:rlo* 1.2         ; 长短边比下限 (A 系列约 1.414)
      *hp:rhi* 1.9         ; 长短边比上限
      *hp:anyblock* nil)   ; T = 不看图块名字, 尺寸像图框的图块都算

;; 对象的外框 (x1 y1 x2 y2)
(defun hp:bbox (obj / mn mx)
  (if (not (vl-catch-all-error-p
             (vl-catch-all-apply 'vla-GetBoundingBox (list obj 'mn 'mx))))
    (progn
      (setq mn (vlax-safearray->list mn)
            mx (vlax-safearray->list mx))
      (list (car mn) (cadr mn) (car mx) (cadr mx)))))

(defun hp:ok (r / w h)
  (setq w (- (nth 2 r) (nth 0 r))
        h (- (nth 3 r) (nth 1 r)))
  (and (> w 0) (> h 0)
       (>= (min w h) *hp:minside*)
       (<= *hp:rlo* (/ (max w h) (min w h)) *hp:rhi*)))

;; 4 个点 (闭合) 或 5 个点 (首尾相同) 的水平/垂直矩形 -> 外框
(defun hp:rect-from-pts (pts closed / i p q ok)
  (cond
    ((and (= (length pts) 5) (< (distance (car pts) (last pts)) 0.01))
      (setq pts (reverse (cdr (reverse pts)))))
    ((and (= (length pts) 4) closed))
    (T (setq pts nil)))
  (if (= (length pts) 4)
    (progn
      (setq ok T i 0)
      (repeat 4
        (setq p (nth i pts)
              q (nth (rem (1+ i) 4) pts))
        (if (not (or (< (abs (- (car p) (car q))) 0.5)
                     (< (abs (- (cadr p) (cadr q))) 0.5)))
          (setq ok nil))
        (setq i (1+ i)))
      (if ok
        (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
              (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts)))))))

(defun hp:pl-rect (e / d fl)
  (setq d  (entget e)
        fl (cdr (assoc 70 d)))
  (hp:rect-from-pts
    (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d))
    (and fl (= 1 (logand 1 fl)))))

;; 旧式 POLYLINE (顶点是后面跟着的 VERTEX 对象)
(defun hp:old-rect (e / d fl en d2 pts)
  (setq d  (entget e)
        fl (cdr (assoc 70 d))
        en (entnext e))
  (while (and en (= (cdr (assoc 0 (setq d2 (entget en)))) "VERTEX"))
    (setq pts (cons (cdr (assoc 10 d2)) pts)
          en  (entnext en)))
  (hp:rect-from-pts (reverse pts) (and fl (= 1 (logand 1 fl)))))

(defun hp:vhas (vs x ylo yhi tol)
  (vl-some
    '(lambda (v)
       (and (< (abs (- (caddr v) x)) tol)
            (< (abs (- (car v) ylo)) tol)
            (< (abs (- (cadr v) yhi)) tol)))
    vs))

;; 四条直线围成的矩形 (只看长度 >= 短边下限 的水平/垂直线)
(defun hp:line-rects (/ ss i d p q hs vs res a b rest ylo yhi r tol)
  (setq tol 1.0)
  (if (setq ss (ssget "_X" '((0 . "LINE") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i)
            d (entget (ssname ss i))
            p (cdr (assoc 10 d))
            q (cdr (assoc 11 d)))
      (cond
        ((and (< (abs (- (cadr p) (cadr q))) tol)
              (>= (abs (- (car p) (car q))) *hp:minside*))
          (setq hs (cons (list (min (car p) (car q)) (max (car p) (car q)) (cadr p)) hs)))
        ((and (< (abs (- (car p) (car q))) tol)
              (>= (abs (- (cadr p) (cadr q))) *hp:minside*))
          (setq vs (cons (list (min (cadr p) (cadr q)) (max (cadr p) (cadr q)) (car p)) vs))))))
  ;; 水平线按左端点排序, 只和左端点相同的线配对
  (if hs
    (setq hs (mapcar '(lambda (k) (nth k hs))
                     (vl-sort-i hs '(lambda (a b) (< (car a) (car b)))))))
  (while hs
    (setq a (car hs) rest (cdr hs))
    (while (and rest (< (- (car (car rest)) (car a)) tol))
      (setq b (car rest) rest (cdr rest))
      (if (and (< (abs (- (cadr a) (cadr b))) tol)
               (>= (abs (- (caddr a) (caddr b))) *hp:minside*))
        (progn
          (setq ylo (min (caddr a) (caddr b))
                yhi (max (caddr a) (caddr b))
                r   (list (car a) ylo (cadr a) yhi))
          (if (and (hp:ok r)
                   (hp:vhas vs (car a)  ylo yhi tol)
                   (hp:vhas vs (cadr a) ylo yhi tol))
            (setq res (cons r res))))))
    (setq hs (cdr hs)))
  res)

;; 找出所有候选图框
(defun hp:candidates (/ ss i e r res name)
  (if (setq ss (ssget "_X" '((0 . "LWPOLYLINE") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i))
      (if (setq r (hp:pl-rect (ssname ss i)))
        (setq res (cons r res)))))
  (if (setq ss (ssget "_X" '((0 . "POLYLINE") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i))
      (if (setq r (hp:old-rect (ssname ss i)))
        (setq res (cons r res)))))
  (if (setq ss (ssget "_X" '((0 . "INSERT") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i)
            e (ssname ss i)
            name (strcase (cdr (assoc 2 (entget e)))))
      (if (or *hp:anyblock*
              (wcmatch name "*图框*,*图幅*,*FRAME*,*BORDER*,*SHEET*"))
        (if (setq r (hp:bbox (vlax-ename->vla-object e)))
          (setq res (cons r res))))))
  (append res (hp:line-rects)))

(defun hp:inside (a b tol)
  (and (>= (nth 0 a) (- (nth 0 b) tol)) (>= (nth 1 a) (- (nth 1 b) tol))
       (<= (nth 2 a) (+ (nth 2 b) tol)) (<= (nth 3 a) (+ (nth 3 b) tol))))

;; 只留最外层 (去掉图框里面的内框、重复框)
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

;; 按给定条件自动识别一轮
(defun hp:auto (minside rlo rhi anyblock)
  (setq *hp:minside* minside *hp:rlo* rlo *hp:rhi* rhi *hp:anyblock* anyblock)
  (hp:outermost (vl-remove-if-not 'hp:ok (hp:candidates)) 1.0))

;; 一个对象的外框 (直线和多段线直接读坐标, 速度快)
(defun hp:ent-bbox (e / d et pts)
  (setq d (entget e) et (cdr (assoc 0 d)))
  (cond
    ((= et "LINE")
      (setq pts (list (cdr (assoc 10 d)) (cdr (assoc 11 d)))))
    ((= et "LWPOLYLINE")
      (setq pts (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d)))))
  (if pts
    (list (apply 'min (mapcar 'car pts)) (apply 'min (mapcar 'cadr pts))
          (apply 'max (mapcar 'car pts)) (apply 'max (mapcar 'cadr pts)))
    (hp:bbox (vlax-ename->vla-object e))))

;; 手动点的框通常点得偏松, 导出会四周留白:
;; 收紧到框里面对象的实际外框 (再留 0.3% 的余量)
(defun hp:tighten (fr / ss i b x1 y1 x2 y2 pad)
  (if (setq ss (ssget "_W" (list (nth 0 fr) (nth 1 fr)) (list (nth 2 fr) (nth 3 fr))
                      '((0 . "LINE,LWPOLYLINE,POLYLINE,INSERT"))))
    (progn
      (repeat (setq i (sslength ss))
        (setq i (1- i))
        (if (setq b (hp:ent-bbox (ssname ss i)))
          (setq x1 (if x1 (min x1 (nth 0 b)) (nth 0 b))
                y1 (if y1 (min y1 (nth 1 b)) (nth 1 b))
                x2 (if x2 (max x2 (nth 2 b)) (nth 2 b))
                y2 (if y2 (max y2 (nth 3 b)) (nth 3 b)))))
      (if (and x1
               (>= (* (- x2 x1) (- y2 y1))
                   (* 0.5 (- (nth 2 fr) (nth 0 fr)) (- (nth 3 fr) (nth 1 fr)))))
        (progn
          (setq pad (* 0.003 (max (- x2 x1) (- y2 y1))))
          (list (- x1 pad) (- y1 pad) (+ x2 pad) (+ y2 pad)))
        fr))
    fr))

;; 排序: 从上到下, 同一行从左到右
(defun hp:cy (f) (/ (+ (nth 1 f) (nth 3 f)) 2.0))

(defun hp:row (l)
  (mapcar '(lambda (i) (nth i l))
          (vl-sort-i l '(lambda (a b) (< (car a) (car b))))))

(defun hp:sort (fr / hs tol out cur top f)
  (setq hs  (mapcar '(lambda (f) (- (nth 3 f) (nth 1 f))) fr)
        tol (* 0.6 (nth (nth (/ (length hs) 2) (vl-sort-i hs '<)) hs))
        fr  (mapcar '(lambda (i) (nth i fr))
                    (vl-sort-i fr '(lambda (a b) (> (hp:cy a) (hp:cy b))))))
  (foreach f fr
    (if (and cur (< (- top (hp:cy f)) tol))
      (setq cur (cons f cur))
      (progn
        (if cur (setq out (append out (hp:row cur))))
        (setq cur (list f) top (hp:cy f)))))
  (if cur (setq out (append out (hp:row cur))))
  out)

;; 没找到时输出的诊断信息
(defun hp:count (type / ss)
  (if (setq ss (ssget "_X" (list (cons 0 type) (cons 410 "Model"))))
    (sslength ss)
    0))

(defun hp:report (/ ss i e r lst n x)
  (princ "\n--- 诊断信息 (请把下面几行发给我) ---")
  (princ (strcat "\n模型空间: 直线 " (itoa (hp:count "LINE"))
                 ", 多段线 " (itoa (hp:count "LWPOLYLINE"))
                 ", 旧式多段线 " (itoa (hp:count "POLYLINE"))
                 ", 图块 " (itoa (hp:count "INSERT"))
                 ", 文字 " (itoa (+ (hp:count "TEXT") (hp:count "MTEXT")))
                 ", 标注 " (itoa (hp:count "DIMENSION"))))
  ;; 最大的矩形多段线
  (setq lst nil)
  (if (setq ss (ssget "_X" '((0 . "LWPOLYLINE") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i))
      (if (setq r (hp:pl-rect (ssname ss i)))
        (setq lst (cons (list (* (- (nth 2 r) (nth 0 r)) (- (nth 3 r) (nth 1 r)))
                              (- (nth 2 r) (nth 0 r)) (- (nth 3 r) (nth 1 r)))
                        lst)))))
  (if lst
    (progn
      (setq lst (mapcar '(lambda (k) (nth k lst))
                        (vl-sort-i lst '(lambda (a b) (> (car a) (car b))))) n 0)
      (princ "\n最大的矩形多段线 (宽 x 高):")
      (foreach x lst
        (if (< n 5)
          (princ (strcat "\n  " (rtos (cadr x) 2 1) " x " (rtos (caddr x) 2 1))))
        (setq n (1+ n))))
    (princ "\n没有矩形多段线。"))
  ;; 最大的图块
  (setq lst nil)
  (if (setq ss (ssget "_X" '((0 . "INSERT") (410 . "Model"))))
    (repeat (setq i (sslength ss))
      (setq i (1- i)
            e (ssname ss i)
            r (hp:bbox (vlax-ename->vla-object e)))
      (if r
        (setq lst (cons (list (* (- (nth 2 r) (nth 0 r)) (- (nth 3 r) (nth 1 r)))
                              (cdr (assoc 2 (entget e)))
                              (- (nth 2 r) (nth 0 r)) (- (nth 3 r) (nth 1 r)))
                        lst)))))
  (if lst
    (progn
      (setq lst (mapcar '(lambda (k) (nth k lst))
                        (vl-sort-i lst '(lambda (a b) (> (car a) (car b))))) n 0)
      (princ "\n最大的图块 (名称 宽 x 高):")
      (foreach x lst
        (if (< n 5)
          (princ (strcat "\n  " (cadr x) "  " (rtos (caddr x) 2 1)
                         " x " (rtos (cadddr x) 2 1))))
        (setq n (1+ n))))))

;; 选纸张: 最接近图框大小的 ISO A 系列, 并且纸张方向要和图框一致
;; 返回需要的打印旋转 (0 或 1)
(defun hp:set-media (lay w h / sizes best bd n names pat found first pw ph s nm)
  (setq sizes '((0 1189.0 841.0) (1 841.0 594.0) (2 594.0 420.0)
                (3 420.0 297.0) (4 297.0 210.0))
        bd 1e99)
  (foreach s sizes
    (setq n (abs (log (/ (* w h) (* (cadr s) (caddr s))))))
    (if (< n bd) (setq bd n best (car s))))
  (setq names (vlax-safearray->list
                (vlax-variant-value (vla-GetCanonicalMediaNames lay)))
        pat (strcat "ISO_A" (itoa best) "_(*"))
  (foreach nm names
    (if (and (null found) (wcmatch (strcase nm) pat))
      (progn
        (if (null first) (setq first nm))
        (vl-catch-all-apply 'vla-put-CanonicalMediaName (list lay nm))
        (if (not (vl-catch-all-error-p
                   (vl-catch-all-apply 'vla-GetPaperSize (list lay 'pw 'ph))))
          (if (eq (>= pw ph) (>= w h)) (setq found nm))))))
  (cond
    (found (vla-put-CanonicalMediaName lay found) 0)
    (first (vla-put-CanonicalMediaName lay first) 1)
    (T 0)))

;; 线宽: 取最接近的标准值 (单位 0.01mm)
(defun hp:lwval (mm / best bd x)
  (setq bd 1e9)
  (foreach x '(0 5 9 13 15 18 20 25 30 35 40 50 53 60 70 80 90 100 106 120 140 158 200 211)
    (if (< (abs (- x (* mm 100.0))) bd)
      (setq bd (abs (- x (* mm 100.0))) best x)))
  best)

;; 把过细的图层线宽临时加粗到 minlw, 返回原值列表 (用来还原)
(defun hp:lw-up (doc minlw / l lw lst)
  (vlax-for l (vla-get-Layers doc)
    (setq lw (vla-get-Lineweight l))
    (if (and (>= lw 0) (< lw minlw))
      (progn
        (setq lst (cons (cons l lw) lst))
        (vl-catch-all-apply 'vla-put-Lineweight (list l minlw)))))
  lst)

(defun hp:lw-restore (lst)
  (foreach p lst
    (vl-catch-all-apply 'vla-put-Lineweight (list (car p) (cdr p)))))

;; 把一个图框打印成一页 PDF
(defun hp:plot (lay plt fr file / w h rot ll ur ss pt)
  (setq w (- (nth 2 fr) (nth 0 fr))
        h (- (nth 3 fr) (nth 1 fr)))
  (if (findfile file) (vl-file-delete file))
  (vl-catch-all-apply 'vla-put-ConfigName (list lay "DWG To PDF.pc3"))
  (vl-catch-all-apply 'vla-RefreshPlotDeviceInfo (list lay))
  (vl-catch-all-apply 'vla-put-PaperUnits (list lay 1))
  (setq rot (vl-catch-all-apply 'hp:set-media (list lay w h)))
  (if (or (null rot) (vl-catch-all-error-p rot)) (setq rot 0))
  (vl-catch-all-apply 'vla-put-PlotRotation (list lay rot))
  (vl-catch-all-apply 'vla-put-StandardScale (list lay 0))
  (vl-catch-all-apply 'vla-put-CenterPlot (list lay :vlax-true))
  (vl-catch-all-apply 'vla-put-PlotWithLineweights (list lay :vlax-true))
  (vl-catch-all-apply 'vla-put-PlotWithPlotStyles (list lay :vlax-true))
  (vl-catch-all-apply 'vla-put-StyleSheet (list lay "monochrome.ctb"))
  (setq ss (vl-catch-all-apply 'vla-get-StyleSheet (list lay)))
  (setq *hp:ctb-bad*
        (not (and (= (type ss) 'STR) (= (strcase ss) "MONOCHROME.CTB"))))
  ;; 先设窗口范围, 再把打印范围改成"窗口"; 顺序反了的话第一次会不生效 (按全图打印)
  (setq ll (vlax-make-safearray vlax-vbDouble '(0 . 1))
        ur (vlax-make-safearray vlax-vbDouble '(0 . 1)))
  (vlax-safearray-fill ll (list (nth 0 fr) (nth 1 fr)))
  (vlax-safearray-fill ur (list (nth 2 fr) (nth 3 fr)))
  (vl-catch-all-apply 'vla-SetWindowToPlot (list lay ll ur))
  (vl-catch-all-apply 'vla-put-PlotType (list lay 4))
  (vl-catch-all-apply 'vla-SetWindowToPlot (list lay ll ur))
  (vl-catch-all-apply 'vla-put-PlotType (list lay 4))
  ;; 确认真的是"窗口"才打印, 否则宁可报失败, 也不导出一张错的
  (setq pt (vl-catch-all-apply 'vla-get-PlotType (list lay)))
  (if (equal pt 4)
    (progn
      (vl-catch-all-apply 'vla-PlotToFile (list plt file "DWG To PDF.pc3"))
      (if (findfile file) T))))

(defun hp:pad (n)
  (strcat (if (< n 100) "0" "") (if (< n 10) "0" "") (itoa n)))

;; 在输出文件夹里写一个合并用的 Python 小脚本
(defun hp:write-merge (dir / f)
  (if (setq f (open (strcat dir "merge_pdf.py") "w"))
    (progn
      (foreach s '("import glob, os"
                   "from pypdf import PdfWriter"
                   "d = os.path.dirname(os.path.abspath(__file__))"
                   "out = os.path.join(d, \"merged.pdf\")"
                   "w = PdfWriter()"
                   "files = sorted(glob.glob(os.path.join(d, \"[0-9][0-9][0-9].pdf\")))"
                   "for f in files:"
                   "    w.append(f)"
                   "w.write(out)"
                   "print(\"done:\", len(files), \"pages ->\", out)")
        (write-line s f))
      (close f))))

(defun c:HBPDF (/ *error* doc acad lay plt p1 p2 i fr n dir ok bad file bg k f lw lwsave)
  (setq acad (vlax-get-acad-object)
        doc  (vla-get-ActiveDocument acad)
        bg   (getvar "BACKGROUNDPLOT"))
  (defun *error* (msg)
    (hp:lw-restore lwsave)
    (if bg (setvar "BACKGROUNDPLOT" bg))
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))

  (setvar "TILEMODE" 1)
  ;; 手动指定图框 (每个图框点两个对角点); 直接回车则自动识别
  (while (setq p1 (getpoint (if fr "\n下一个图框的第一个角点 (回车结束): "
                                  "\n手动指定图框: 第一个角点 (直接回车=自动识别): ")))
    (if (setq p2 (getcorner p1 "\n对角点: "))
      (setq fr (cons (list (min (car p1) (car p2)) (min (cadr p1) (cadr p2))
                           (max (car p1) (car p2)) (max (cadr p1) (cadr p2)))
                     fr))))
  (if fr
    (progn
      (princ "\n正在把手动框收紧到图框边缘 ...")
      (setq fr (mapcar 'hp:tighten fr))))
  (if (null fr)
    (progn
      (princ "\n正在识别图框 ...")
      (setq fr (hp:auto 100.0 1.2 1.9 nil))
      (if (null fr)
        (progn
          (princ "\n按标准条件没找到, 放宽条件再找一次 ...")
          (setq fr (hp:auto 30.0 1.1 3.0 T))
          (if fr (princ "\n(用的是放宽后的条件, 请仔细看红框对不对)"))))))

  (if (null fr)
    (progn
      (princ "\n没有识别到图框。可以重新运行, 在提示手动指定图框时点图框的两个对角点。")
      (hp:report))
    (progn
      (setq fr (hp:sort fr) n (length fr))
      (vla-ZoomExtents acad)
      (foreach f fr
        (grdraw (list (nth 0 f) (nth 1 f)) (list (nth 2 f) (nth 1 f)) 1)
        (grdraw (list (nth 2 f) (nth 1 f)) (list (nth 2 f) (nth 3 f)) 1)
        (grdraw (list (nth 2 f) (nth 3 f)) (list (nth 0 f) (nth 3 f)) 1)
        (grdraw (list (nth 0 f) (nth 3 f)) (list (nth 0 f) (nth 1 f)) 1))
      (princ (strcat "\n识别到 " (itoa n) " 个图框 (红框)。"))
      (initget "Yes No")
      (setq k (getkword "\n开始导出? [Yes/No] <Yes>: "))
      (redraw)
      (if (/= k "No")
        (progn
          (setq dir (strcat (getvar "DWGPREFIX") "PDF_out\\"))
          (vl-mkdir (substr dir 1 (1- (strlen dir))))
          (setvar "BACKGROUNDPLOT" 0)
          (initget 6)
          (setq lw (hp:lwval (cond ((getreal "\n最小线宽 (mm) <0.25>: ")) (0.25))))
          (setq lwsave (hp:lw-up doc lw))
          (setq *hp:ctb-bad* nil)
          (setq lay (vla-get-ActiveLayout doc)
                plt (vla-get-Plot doc)
                i 0 ok 0 bad nil)
          (foreach f fr
            (setq i (1+ i) file (strcat dir (hp:pad i) ".pdf"))
            (princ (strcat "\n[" (itoa i) "/" (itoa n) "] " (hp:pad i) ".pdf"))
            (if (hp:plot lay plt f file)
              (setq ok (1+ ok))
              (setq bad (cons i bad))))
          (hp:lw-restore lwsave)
          (setvar "BACKGROUNDPLOT" bg)
          (hp:write-merge dir)
          (princ (strcat "\n完成: 导出 " (itoa ok) " 页, 保存在 " dir))
          (if *hp:ctb-bad*
            (princ "\n注意: 黑白打印样式 monochrome.ctb 没有生效, PDF 可能带颜色。"))
          (if bad
            (princ (strcat "\n这些序号导出失败: "
                           (apply 'strcat
                                  (mapcar '(lambda (x) (strcat (itoa x) " "))
                                          (reverse bad))))))))))
  (princ))

(princ "\nHBPDF v5 已加载, 输入 HBPDF 运行。")
(princ)
