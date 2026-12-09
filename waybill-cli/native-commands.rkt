#lang racket/base
(require racket/list
         waybill/packaging/deb
         waybill/packaging/rpm
         waybill/packaging/appimage
         waybill/packaging/flatpak
         waybill/packaging/snap
         waybill/packaging/pacman
         waybill/packaging/msi
         waybill/packaging/nsis
         waybill/packaging/msix
         waybill/packaging/dmg
         waybill/packaging/pkg)
(provide native-command-specs dispatch-native-command)

;; A single registry owns discovery and dispatch arity. Never resolve
;; arbitrary procedure names or execute commands obtained from JSON.
(struct command (spec invoke) #:transparent)
(define (entry name format arguments tools invoke
               #:choices [choices #hasheq()]
               #:optional [optional '()]
               #:optional-tools [optional-tools #hasheq()])
  (command
   (hasheq 'name name 'format format 'arguments arguments
           'tools tools 'choices choices 'optional_arguments optional
           'optional_tools optional-tools 'mutates_files #t
           'requires_native_tools #t 'trusted_inputs_required #t)
   invoke))

(define msi-architectures '("x64" "arm64" "x86"))
(define registry
  (list
   (entry "build-deb" "deb" '("ROOT" "DESTINATION") '("dpkg-deb") build-deb!)
   (entry "build-rpm" "rpm" '("ROOT" "SPEC" "DESTINATION") '("rpmbuild") build-rpm!)
   (entry "build-appimage" "appimage" '("APPDIR" "DESTINATION") '("appimagetool") build-appimage!)
   (entry "build-flatpak" "flatpak" '("MANIFEST" "DESTINATION" "APP_ID" "BRANCH")
          '("flatpak-builder" "flatpak")
          (lambda (manifest dest id branch)
            (build-flatpak! manifest dest #:app-id id #:branch branch)))
   (entry "build-snap" "snap" '("ROOT" "DESTINATION") '("snap") build-snap!)
   (entry "build-pacman" "pacman" '("RECIPE_DIRECTORY" "DESTINATION") '("makepkg") build-pacman!)
   (entry "build-msi" "msi" '("WXS" "DESTINATION" "ARCH") '("wix")
          (lambda (source dest arch) (build-msi! source dest #:architecture arch))
          #:choices (hasheq 'ARCH msi-architectures))
   (entry "build-nsis" "nsis" '("SCRIPT" "DESTINATION") '("makensis") build-nsis!)
   (entry "build-msix" "msix" '("ROOT" "DESTINATION") '("MakeAppx") build-msix!)
   (entry "build-msix-bundle" "msix-bundle" '("PACKAGE_DIRECTORY" "DESTINATION")
          '("MakeAppx") build-msix-bundle!)
   (entry "build-dmg" "dmg" '("APP" "DESTINATION" "VOLUME_NAME") '("ditto" "hdiutil")
          (lambda (app dest volume [strategy "srcfolder"])
            (build-dmg! app dest #:volume-name volume #:strategy (string->symbol strategy)))
          #:optional '("sized") #:optional-tools (hasheq 'sized '("du")))
   (entry "build-pkg" "pkg" '("ROOT" "DESTINATION" "IDENTIFIER" "VERSION" "INSTALL_LOCATION")
          '("pkgbuild")
          (lambda (root dest id version location)
            (build-pkg! root dest #:identifier id #:version version
                        #:install-location location)))))

(define native-command-specs (map command-spec registry))

(define (dispatch-native-command args invalid)
  (define selected
    (and (pair? args)
         (for/first ([item (in-list registry)]
                     #:when (equal? (car args) (hash-ref (command-spec item) 'name)))
           item)))
  (and selected
       (let* ([spec (command-spec selected)]
              [name (hash-ref spec 'name)]
              [required (hash-ref spec 'arguments)]
              [optional (hash-ref spec 'optional_arguments)]
              [values (cdr args)]
              [n (length required)])
         (unless (or (= (length values) n)
                     (and (pair? optional) (= (length values) (add1 n))
                          (member (last values) optional)))
           (invalid))
         (for ([key (in-list required)] [value (in-list values)])
           (define choices (hash-ref (hash-ref spec 'choices) (string->symbol key) #f))
           (when (and choices (not (member value choices))) (invalid)))
         (apply (command-invoke selected) values)
         (define result (hasheq 'command name 'built #t 'format (hash-ref spec 'format)))
         (cond
           [(equal? name "build-msi") (hash-set result 'architecture (last values))]
           [(equal? name "build-dmg")
            (hash-set result 'strategy (if (= (length values) n) "srcfolder" (last values)))]
           [else result]))))
