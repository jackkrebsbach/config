# Plots in notes: sharp on screen, and as PDF for the export.
options(repr.plot.res = 200, jupyter.plot_mimetypes = c("text/plain", "image/png", "application/pdf"))

# The PDF device wants TRUE here, and warned about "gray" with every plot.
setHook(packageEvent("repr", "onLoad"), function(...) {
  pdf <- repr:::repr_pdf.recordedplot
  formals(pdf)$antialias <- TRUE
  registerS3method("repr_pdf", "recordedplot", pdf, asNamespace("repr"))
})
