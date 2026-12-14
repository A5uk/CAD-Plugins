;;; HBDWG.lsp v5    适用: AutoCAD / 中望CAD / 浩辰CAD (支持 Visual LISP)
;;; HBDWG: 合并文件夹里的 DWG, 每张图的标注字高跟着它自己的折弯注释
;;; HBPP : 手动匹配 (点一个参照文字, 再框选标注)

(vl-load-com)

;; 切换样式时原样保留的属性 (尺寸数值、公差、前后缀、小数位)
(setq *hb:keep*
  '("LinearScaleFactor" "TextPrefix" "TextSuffix" "TextPrecision"
    "PrimaryUnitsPrecision" "SuppressTrailingZeros"
    "ToleranceDisplay" "ToleranceUpperLimit" "ToleranceLowerLimit"
    "TolerancePrecision" "ToleranceHeightScale"))

(defun hb:get (obj prop / r)
  (if (vlax-property-available-p obj prop)
    (progn
      (setq r (vl-catch-all-apply 'vlax-get-property (list obj prop)))
      (if (not (vl-catch-all-error-p r)) r))))

(defun hb:put (obj prop val)
  (if (and val (vlax-property-available-p obj prop T))
    (vl-catch-all-apply 'vlax-put-property (list obj prop val))))

(defun hb:setvar (name val)
  (if (getvar name) (vl-catch-all-apply 'setvar (list name val))))

(defun hb:names (col / r)
  (vlax-for o col (setq r (cons (strcase (vla-get-Name o)) r)))
  r)

;; 新带进来的图块/样式改成唯一名称, 避免后面的文件被同名定义覆盖
(defun hb:isolate (col old prefix / lst name)
  (vlax-for o col (setq lst (cons o lst)))
  (foreach o lst
    (setq name (vla-get-Name o))
    (if (and (/= name "")
             (not (member (strcase name) old))
             (not (wcmatch (strcase name) "`**,_*,*|*,HB_*")))
      (vl-catch-all-apply 'vla-put-Name (list o (strcat prefix name))))))

(defun hb:unlock (doc / l)
  (vlax-for l (vla-get-Layers doc)
    (vl-catch-all-apply 'vla-put-Lock (list l :vlax-false))))

(defun hb:make-style (doc / ts lay ds)
  (setq ts (vla-add (vla-get-TextStyles doc) "HB_TXT"))
  (vl-catch-all-apply 'vla-SetFont (list ts "Arial" :vlax-false :vlax-false 1 34))
  (setq lay (vla-add (vla-get-Layers doc) "HB_DIM"))
  (vl-catch-all-apply 'vla-put-Color (list lay 3))
  (setq ds (vla-add (vla-get-DimStyles doc) "HB_DIM"))
  (foreach v (list (cons "DIMSCALE" 1.0) (cons "DIMLFAC" 1.0)
                   (cons "DIMTXT" 3.5) (cons "DIMASZ" 2.8)
                   (cons "DIMZIN" 8) (cons "DIMDSEP" ".")
                   (cons "DIMTXSTY" "HB_TXT") (cons "DIMTAD" 1)
                   (cons "DIMTIH" 0) (cons "DIMTOH" 0))
    (hb:setvar (car v) (cdr v)))
  (vla-CopyFrom ds doc)
  (vla-put-ActiveDimStyle doc ds))

;; 去掉写死的绝对字高代码 (\H2.5;), 保留相对的 (\H0.7x; 公差用)
(defun hb:strip-h (s / p q start code)
  (setq start 0)
  (while (and (setq p (vl-string-search "\\H" s start))
              (setq q (vl-string-search ";" s p)))
    (setq code (substr s (+ p 3) (- q p 2)))
    (if (wcmatch code "*x")
      (setq start (1+ q))
      (setq s (strcat (substr s 1 p) (substr s (+ q 2)))
            start p)))
  s)

(defun hb:fix-dim (obj h / saved s)
  (setq saved (mapcar '(lambda (p) (cons p (hb:get obj p))) *hb:keep*))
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
  (if (and (setq s (hb:get obj "TextOverride")) (/= s ""))
    (hb:put obj "TextOverride" (hb:strip-h s))))

;; 文字的实际显示高度 (考虑多行文字里的 \H 代码)
(defun hb:text-h (obj / s p q code h)
  (setq h (hb:get obj "Height"))
  (if (null h) (setq h (hb:get obj "TextHeight")))
  (if (and h
           (setq s (hb:get obj "TextString"))
           (setq p (vl-string-search "\\H" s))
           (setq q (vl-string-search ";" s p)))
    (progn
      (setq code (substr s (+ p 3) (- q p 2)))
      (setq h (if (wcmatch code "*x") (* h (atof code)) (atof code)))))
  h)

;; 折弯注释: 带角度, 且带 上/下/折/UP/DOWN 的短文字
(defun hb:bend-p (obj / u)
  (if (setq u (hb:get obj "TextString"))
    (progn
      (setq u (strcase u))
      (and (< (strlen u) 120)
           (wcmatch u "*°*,*%%D*,*\\U+00B0*,*度*")
           (wcmatch u "*上*,*下*,*折*,*UP*,*DOWN*")
           (not (wcmatch u "*±*,*公差*"))))))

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
            (vlax-for o (vla-Item (vla-get-Blocks doc) name)
              (setq sub (cons o sub)))
            (hb:scan doc sub (* sc (abs (vla-get-XScaleFactor obj)))))))
      ((wcmatch kind "*Text,*MLeader")
        (if (and (setq hh (hb:text-h obj)) (> hh 0))
          (progn
            (setq *hb:all* (cons (* hh sc) *hb:all*))
            (if (hb:bend-p obj)
              (setq *hb:bend* (cons (* hh sc) *hb:bend*)))))))))

(defun hb:collect (doc objs)
  (setq *hb:dims* nil *hb:bend* nil *hb:all* nil *hb:seen* nil)
  (hb:scan doc objs 1.0))

;; 中位数 (vl-sort-i 保留重复值)
(defun hb:median (lst)
  (nth (nth (/ (length lst) 2) (vl-sort-i lst '<)) lst))

(defun hb:apply (h)
  (foreach d *hb:dims*
    (hb:fix-dim (car d) (/ h (cdr d)))))

(defun c:HBPP (/ *error* doc pick obj sc th ss i objs)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object)))
  (defun *error* (msg)
    (vla-EndUndoMark doc)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))
  (if (setq pick (nentsel "\n点一下作为参照的折弯注释: "))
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
              (hb:make-style doc)
              (hb:unlock doc)
              (hb:collect doc objs)
              (hb:apply (* th sc))
              (vla-Regen doc 1)
              (vla-EndUndoMark doc)
              (princ (strcat "\n已调整 " (itoa (length *hb:dims*)) " 个标注。")))))
        (princ "\n点到的不是文字。"))))
  (princ))

;; ---------------- 图框识别 (用来把各个文件的图框对齐到同一条水平线) ----------------
(defun hb:bbox (obj / mn mx)
  (if (not (vl-catch-all-error-p
             (vl-catch-all-apply 'vla-GetBoundingBox (list obj 'mn 'mx))))
    (progn
      (setq mn (vlax-safearray->list mn)
            mx (vlax-safearray->list mx))
      (list (car mn) (cadr mn) (car mx) (cadr mx)))))

(defun hb:fr-ok (r / w h)
  (setq w (- (nth 2 r) (nth 0 r))
        h (- (nth 3 r) (nth 1 r)))
  (and (> w 0) (> h 0)
       (>= (min w h) 100.0)
       (<= 1.2 (/ (max w h) (min w h)) 1.9)))

(defun hb:fr-rect (pts closed / i p q ok)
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

(defun hb:fr-inside (a b tol)
  (and (>= (nth 0 a) (- (nth 0 b) tol)) (>= (nth 1 a) (- (nth 1 b) tol))
       (<= (nth 2 a) (+ (nth 2 b) tol)) (<= (nth 3 a) (+ (nth 3 b) tol))))

(defun hb:fr-outer (lst tol / res i j keep a b)
  (setq i 0)
  (foreach a lst
    (setq keep T j 0)
    (foreach b lst
      (if (and keep (/= i j) (hb:fr-inside a b tol)
               (or (not (hb:fr-inside b a tol)) (< j i)))
        (setq keep nil))
      (setq j (1+ j)))
    (if keep (setq res (cons a res)))
    (setq i (1+ i)))
  (reverse res))

(defun hb:fr-vhas (vs x ylo yhi tol)
  (vl-some
    '(lambda (v)
       (and (< (abs (- (caddr v) x)) tol)
            (< (abs (- (car v) ylo)) tol)
            (< (abs (- (cadr v) yhi)) tol)))
    vs))

;; 在一组对象 (图块定义里的) 中找图框, 返回外框 (x1 y1 x2 y2), 找不到返回 nil
(defun hb:fr-find (objs / o d et r res hs vs a b rest ylo yhi tol p q fl)
  (setq tol 1.0)
  (foreach o objs
    (setq d  (entget (vlax-vla-object->ename o))
          et (cdr (assoc 0 d)))
    (cond
      ((= et "LWPOLYLINE")
        (setq fl (cdr (assoc 70 d)))
        (if (setq r (hb:fr-rect
                      (mapcar 'cdr (vl-remove-if-not '(lambda (x) (= (car x) 10)) d))
                      (and fl (= 1 (logand 1 fl)))))
          (if (hb:fr-ok r) (setq res (cons r res)))))
      ((= et "LINE")
        (setq p (cdr (assoc 10 d)) q (cdr (assoc 11 d)))
        (cond
          ((and (< (abs (- (cadr p) (cadr q))) tol)
                (>= (abs (- (car p) (car q))) 100.0))
            (setq hs (cons (list (min (car p) (car q)) (max (car p) (car q)) (cadr p)) hs)))
          ((and (< (abs (- (car p) (car q))) tol)
                (>= (abs (- (cadr p) (cadr q))) 100.0))
            (setq vs (cons (list (min (cadr p) (cadr q)) (max (cadr p) (cadr q)) (car p)) vs)))))
      ((= et "INSERT")
        (if (wcmatch (strcase (cdr (assoc 2 d))) "*图框*,*图幅*,*FRAME*,*BORDER*,*SHEET*")
          (if (and (setq r (hb:bbox o)) (hb:fr-ok r))
            (setq res (cons r res)))))))
  (if hs
    (setq hs (mapcar '(lambda (k) (nth k hs))
                     (vl-sort-i hs '(lambda (a b) (< (car a) (car b)))))))
  (while hs
    (setq a (car hs) rest (cdr hs))
    (while (and rest (< (- (car (car rest)) (car a)) tol))
      (setq b (car rest) rest (cdr rest))
      (if (and (< (abs (- (cadr a) (cadr b))) tol)
               (>= (abs (- (caddr a) (caddr b))) 100.0))
        (progn
          (setq ylo (min (caddr a) (caddr b))
                yhi (max (caddr a) (caddr b))
                r   (list (car a) ylo (cadr a) yhi))
          (if (and (hb:fr-ok r)
                   (hb:fr-vhas vs (car a)  ylo yhi tol)
                   (hb:fr-vhas vs (cadr a) ylo yhi tol))
            (setq res (cons r res))))))
    (setq hs (cdr hs)))
  (if (setq res (hb:fr-outer res tol))
    (list (apply 'min (mapcar '(lambda (r) (nth 0 r)) res))
          (apply 'min (mapcar '(lambda (r) (nth 1 r)) res))
          (apply 'max (mapcar '(lambda (r) (nth 2 r)) res))
          (apply 'max (mapcar '(lambda (r) (nth 3 r)) res)))))

;; 刚插入的文件 (图块 tmp, 放在原点) 的图框外框; 找不到返回 nil
(defun hb:frame-of (doc tmp bb / bd objs o org f r)
  (setq r (vl-catch-all-apply
            '(lambda ()
               (setq bd (vla-Item (vla-get-Blocks doc) (vl-filename-base tmp)))
               (vlax-for o bd (setq objs (cons o objs)))
               (setq org (vlax-safearray->list
                           (vlax-variant-value (vla-get-Origin bd))))
               (if (setq f (hb:fr-find objs))
                 (list (- (nth 0 f) (car org)) (- (nth 1 f) (cadr org))
                       (- (nth 2 f) (car org)) (- (nth 3 f) (cadr org)))))
            nil))
  (if (and r (not (vl-catch-all-error-p r)) (hb:fr-inside r bb 1.0)) r))

;; 摆放一行: 图框对齐到同一条水平线, 文件名在这一行的同一高度
;; items: 每项 (文件名 图块引用 临时文件 外框 对齐线y 文字高 间距), y: 这一行顶部
;; 返回下一行的顶部 y
(defun hb:place-row (doc ms items y k / x up dn lh gp yl it f ref tmp bb ay w res objs txt)
  (setq up 0.0 dn 0.0 lh 1.0 gp 0.0)
  (foreach it items
    (setq bb (nth 3 it) ay (nth 4 it)
          up (max up (- (nth 3 bb) ay))
          dn (max dn (- ay (nth 1 bb)))
          lh (max lh (nth 5 it))
          gp (max gp (nth 6 it))))
  (setq yl (- y (* 2 lh) up) x 0.0)
  (foreach it items
    (setq f (nth 0 it) ref (nth 1 it) tmp (nth 2 it)
          bb (nth 3 it) ay (nth 4 it)
          w (- (nth 2 bb) (nth 0 bb)))
    (vla-Move ref (vlax-3d-point '(0.0 0.0 0.0))
                  (vlax-3d-point (list (- x (nth 0 bb)) (- yl ay) 0.0)))
    (setq res (vl-catch-all-apply 'vla-Explode (list ref)))
    (if (vl-catch-all-error-p res)
      (setq *hb:msgs* (cons (strcat f "  (无法分解, 标注未改)") *hb:msgs*))
      (progn
        (vla-Delete ref)
        (hb:unlock doc)
        (setq objs (vl-catch-all-apply
                     '(lambda ()
                        (vlax-safearray->list (vlax-variant-value res)))
                     nil))
        (if (not (vl-catch-all-error-p objs))
          (progn
            (hb:collect doc objs)
            (cond
              ((null *hb:dims*))
              (*hb:bend* (hb:apply (* k (hb:median *hb:bend*))))
              (*hb:all*
                (hb:apply (* k (hb:median *hb:all*)))
                (setq *hb:msgs* (cons (strcat f "  (没找到折弯注释, 按图中常见字高)") *hb:msgs*)))
              (T
                (setq *hb:msgs* (cons (strcat f "  (没有可参照的文字, 标注未改)") *hb:msgs*)))))
          (setq *hb:msgs* (cons (strcat f "  (标注未处理)") *hb:msgs*)))))
    (setq txt (vla-AddText ms (vl-filename-base f)
                (vlax-3d-point (list x (+ yl up (* 0.5 lh)) 0.0)) lh))
    (vl-catch-all-apply 'vla-put-StyleName (list txt "HB_TXT"))
    (vl-catch-all-apply
      '(lambda () (vla-Delete (vla-Item (vla-get-Blocks doc) (vl-filename-base tmp))))
      nil)
    (setq *hb:ok* (1+ *hb:ok*)
          x (+ x (max w (* lh (strlen f))) (nth 6 it))))
  (- yl dn gp))

(defun c:HBDWG (/ *error* doc ms file dir files self k per alg olds cols names
                  y row i tmp stamp ref bb w ht fb ay)
  (setq doc (vla-get-ActiveDocument (vlax-get-acad-object))
        ms  (vla-get-ModelSpace doc))

  (defun *error* (msg)
    (foreach v olds (hb:setvar (car v) (cdr v)))
    (vla-EndUndoMark doc)
    (if msg (princ (strcat "\n中断: " msg)))
    (princ))

  (setq file nil)
  (if (> (vla-get-Count ms) 0)
    (princ "\n请先新建一张空白图纸, 再运行 HBDWG。")
    (setq file (getfiled "选择要合并的文件夹里的任意一个DWG" "" "dwg" 0)))

  (if file
    (progn
      (setq dir  (strcat (vl-filename-directory file) "\\")
            self (strcase (strcat (getvar "DWGPREFIX") (getvar "DWGNAME")))
            files (vl-remove-if
                    '(lambda (f) (= (strcase (strcat dir f)) self))
                    (vl-directory-files dir "*.dwg" 1))
            files (vl-sort files '<))

      (initget 6)
      (setq k (cond ((getreal "\n标注字高 = 折弯注释字高 × <1.0>: ")) (1.0)))
      (initget 6)
      (setq per (cond ((getint "\n每行放几张图 <5>: ")) (5)))
      (initget "Top Bottom Center")
      (setq alg (cond ((getkword "\n图框对齐到同一条线 [Top顶边/Bottom底边/Center中线] <Top>: "))
                      ("Top")))

      (vla-StartUndoMark doc)
      (setq olds (mapcar '(lambda (v) (cons v (getvar v)))
                         '("INSUNITS" "INSUNITSDEFSOURCE" "INSUNITSDEFTARGET")))
      (foreach v olds (hb:setvar (car v) 0))
      (hb:make-style doc)
      (setq cols (list (vla-get-Blocks doc)
                       (vla-get-TextStyles doc)
                       (vla-get-DimStyles doc)))
      (foreach c cols (hb:isolate c nil "BASE_"))

      (setq y 0.0 row nil i 0 *hb:ok* 0 *hb:msgs* nil
            stamp (rtos (* 1e6 (- (getvar "CDATE") (fix (getvar "CDATE")))) 2 0))

      (foreach f files
        (setq i (1+ i)
              tmp (strcat (getvar "TEMPPREFIX") "HB_" stamp "_" (itoa i) ".dwg")
              ref nil
              names (mapcar 'hb:names cols))
        (princ (strcat "\n[" (itoa i) "/" (itoa (length files)) "] " f))
        (if (findfile tmp) (vl-file-delete tmp))
        (if (vl-file-copy (strcat dir f) tmp)
          (setq ref (vl-catch-all-apply 'vla-InsertBlock
                      (list ms (vlax-3d-point '(0 0 0)) tmp 1.0 1.0 1.0 0.0))))
        (if (findfile tmp) (vl-file-delete tmp))
        (cond
          ((or (null ref) (vl-catch-all-error-p ref))
            (setq *hb:msgs* (cons (strcat f "  (无法插入)") *hb:msgs*)))
          ((null (setq bb (hb:bbox ref)))
            (setq *hb:msgs* (cons (strcat f "  (模型空间为空或无法计算范围)") *hb:msgs*))
            (vl-catch-all-apply 'vla-Delete (list ref)))
          (T
            ;; 马上把这个文件带来的图块/样式改成唯一名称, 避免被后面的文件覆盖
            (mapcar '(lambda (c old) (hb:isolate c old (strcat "F" (itoa i) "_")))
                    cols names)
            (setq w  (- (nth 2 bb) (nth 0 bb))
                  ht (- (nth 3 bb) (nth 1 bb))
                  fb (hb:frame-of doc tmp bb))
            (if (null fb)
              (setq fb bb
                    *hb:msgs* (cons (strcat f "  (没识别到图框, 按整体外框对齐)") *hb:msgs*)))
            (setq ay (cond ((= alg "Bottom") (nth 1 fb))
                           ((= alg "Center") (/ (+ (nth 1 fb) (nth 3 fb)) 2.0))
                           (T (nth 3 fb)))
                  row (cons (list f ref tmp bb ay
                                  (max 1.0 (* 0.02 (max w ht)))
                                  (* 0.1 (max w ht)))
                            row))
            (if (= (length row) per)
              (setq y (hb:place-row doc ms (reverse row) y k) row nil)))))

      (if row (setq y (hb:place-row doc ms (reverse row) y k)))

      (foreach v olds (hb:setvar (car v) (cdr v)))
      (vla-Regen doc 1)
      (vla-ZoomExtents (vlax-get-acad-object))
      (vla-EndUndoMark doc)

      (princ (strcat "\n完成: 合并 " (itoa *hb:ok*) " 个文件。"))
      (if *hb:msgs*
        (progn
          (princ "\n以下文件请检查:")
          (foreach m (reverse *hb:msgs*) (princ (strcat "\n  " m)))))))
  (princ))

(princ "\nHBDWG v5 已加载: HBDWG 合并图纸, HBPP 手动匹配字高。")
(princ)
