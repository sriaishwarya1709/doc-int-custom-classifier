let selectedFile;
let previewUrl;
const fileInput = document.querySelector("#file");
const analyzeButton = document.querySelector("#analyze");
const sampleButton = document.querySelector("#sample");
const statusText = document.querySelector("#status");

function choose(file) {
  selectedFile = file;
  document.querySelector("#results").hidden = true;
  document.querySelector("#selected").textContent = file ? `${file.name} (${(file.size / 1024).toFixed(1)} KB)` : "No PDF selected.";
  analyzeButton.disabled = !file;
  if (previewUrl) URL.revokeObjectURL(previewUrl);
  previewUrl = file ? URL.createObjectURL(file) : undefined;
  document.querySelector("#preview").src = previewUrl || "about:blank";
}

fileInput.addEventListener("change", () => choose(fileInput.files[0]));
sampleButton.addEventListener("click", async () => {
  try {
    const response = await fetch("/sample.pdf");
    if (!response.ok) throw new Error("Sample PDF could not be loaded.");
    choose(new File([await response.blob()], "mortgage-package.pdf", {type: "application/pdf"}));
    statusText.textContent = "Sample loaded. Click Analyze to make a live Azure call.";
  } catch (error) { statusText.textContent = error.message; }
});

fetch("/api/classifier").then(async response => {
  if (!response.ok) throw new Error("Classifier details could not be loaded.");
  const model = await response.json();
  document.querySelector("#model").textContent =
    `${model.classifierId} | API ${model.apiVersion} | ${model.classes.join(", ")} | ${model.endpoint}`;
}).catch(error => { document.querySelector("#model").textContent = error.message; });

analyzeButton.addEventListener("click", async () => {
  if (!selectedFile) return;
  analyzeButton.disabled = true;
  sampleButton.disabled = true;
  fileInput.disabled = true;
  document.querySelector("#results").hidden = true;
  statusText.textContent = "Analyzing the complete PDF with Azure. This can take a few minutes...";
  try {
    const response = await fetch("/api/analyze", {
      method: "POST", headers: {"Content-Type": "application/pdf"}, body: selectedFile
    });
    const result = await response.json();
    if (!response.ok) throw new Error(result.error || "Analysis failed.");
    document.querySelector("#summary").textContent =
      `${result.pageCount} pages; ${result.documentCount} documents. ` +
      (result.safePageCoverage ? "Every page is covered exactly once." :
        `Splitting blocked: missing pages ${result.missingPages.join(", ")}; overlapping pages ${result.overlappingPages.join(", ")}.`);
    const rows = document.querySelector("#rows");
    rows.replaceChildren();
    for (const segment of result.segments) {
      const row = document.createElement("tr");
      for (const value of [segment.docType, `${segment.startPage}-${segment.endPage}`,
        `${(segment.confidence * 100).toFixed(1)}%`, segment.needsReview ? "Needs review" : "Not flagged"]) {
        const cell = document.createElement("td");
        cell.textContent = value;
        row.append(cell);
      }
      rows.append(row);
    }
    const downloads = document.querySelector("#downloads");
    downloads.replaceChildren();
    const names = ["predicted-documents.csv", "azure-response.json"];
    if (result.safePageCoverage) names.unshift("split-documents.zip");
    for (const name of names) {
      const link = document.createElement("a");
      link.href = `/download/${result.runId}/${name}`;
      link.textContent = `Download ${name}`;
      downloads.append(link);
    }
    document.querySelector("#results").hidden = false;
    statusText.textContent = "Live Azure analysis complete. Results are saved locally.";
  } catch (error) {
    statusText.textContent = `Error: ${error.message}`;
  } finally {
    analyzeButton.disabled = false;
    sampleButton.disabled = false;
    fileInput.disabled = false;
  }
});
