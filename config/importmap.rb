# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"

pin "invitation-qr-generator", to: "invitation-qr-generator.js", preload: false
# jsQR 1.4.0, upstream dist/jsQR.js (cozmo/jsQR), Apache 2.0. Loaded only when the scanner needs it.
pin "jsqr", to: "jsQR.js", preload: false
