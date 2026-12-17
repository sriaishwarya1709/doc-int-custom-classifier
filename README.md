# Mortgage package classification experiment

## Studio-native Content Understanding demo

**A separate Content Understanding analyzer is now deployed and tested** on the
Foundry resource already configured in the combined Studio:

| Setting | Value |
| --- | --- |
| Resource | `rg-mortgage-classifier-demo-resource-6417` |
| Resource group | `rg-mortgage-classifier-demo` |
| Resource region | Sweden Central |
| Analyzer ID | `mortgage_package_studio_demo` |
| API version | `2025-11-01` GA |
| Completion model | Existing `gpt-5` deployment through the resource's defaults |

This is **not an import or rename of the Document Intelligence classifier**.
Content Understanding uses descriptive categories and its completion model,
rather than our 30-document supervised classifier training. Both demos use the
same held-out 25-page synthetic package. The independently measured Content
Understanding run also matched **all nine document instances and eight internal
boundaries**, including adjacent bank-statement revisions. These synthetic
results do not establish production accuracy or comparative cost.

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart TD
    CuDefinition["Six document category descriptions"]
    CuStudio["Content Understanding Studio"]
    CuPython["Python create and test workflow"]
    CuAnalyzer["Mortgage segmentation analyzer"]
    CuModel["Existing GPT-5 model deployment"]
    CuPdf["Full 25-page synthetic PDF"]
    CuResults["Nine category and page-range segments"]
    CuEvidence["Saved response and local evaluation"]
    CuDefinition -->|"Create analyzer"| CuPython
    CuPython -->|"PUT definition"| CuAnalyzer
    CuStudio -->|"View and test analyzer"| CuAnalyzer
    CuPdf -->|"Binary API upload"| CuPython
    CuPython -->|"Analyze PDF"| CuAnalyzer
    CuAnalyzer -->|"Completion"| CuModel
    CuModel -->|"Classify and segment"| CuResults
    CuResults -->|"Compare with local ground truth"| CuEvidence
```

### Customer demo in Studio

1. Open [Content Understanding Studio Build](https://contentunderstanding.ai.azure.com/build).
2. In Settings, select the **existing**
   `rg-mortgage-classifier-demo-resource-6417` Foundry resource. Do not create
   another resource or deploy additional models for this demo.
3. Go to **Build**, select **Analyzer list**, select the same resource in its
   dropdown, and click **Refresh**.
4. Locate **`mortgage_package_studio_demo`**. Open its analyzer details and use
   the testing action exposed by Studio to upload
   [mortgage-package.pdf](demo/mortgage-package.pdf) and run analysis.
5. Show the predicted categories and page ranges, particularly bank statements
   at **2-5** and **6-9**. Each analysis incurs Content Understanding/model charges.

The analyzer's Get and List APIs have been verified. The signed-in Studio test
screen has not been inspected by this coding session, so exact action labels
may differ. An API-created analyzer does not automatically create a Studio
authoring project. If an authoring project is required, use the Studio
classification-project workflow and the same categories in the definition below;
do not claim the original Document Intelligence model was imported.

| Artifact | Link |
| --- | --- |
| Reproducible analyzer definition | [analyzer.json](content-understanding/analyzer.json) |
| Python create and test workflow | [content_understanding_demo.py](content_understanding_demo.py) |
| Actual analyzer resource definition | [Saved analyzer](demo/cu-runs/d919e3551cfc49039b2115a632423ad2/analyzer.json) |
| Actual Content Understanding response | [Azure response](demo/cu-runs/d919e3551cfc49039b2115a632423ad2/azure-response.json) |
| Separate metrics | [Metrics](demo/cu-runs/d919e3551cfc49039b2115a632423ad2/metrics.json) |
| Predicted ranges | [CSV](demo/cu-runs/d919e3551cfc49039b2115a632423ad2/predicted-documents.csv) |

After Azure CLI sign-in, test the existing analyzer without recreating it:

```powershell
python .\content_understanding_demo.py `
    --subscription YOUR-SUBSCRIPTION-ID `
    --endpoint https://rg-mortgage-classifier-demo-resource-6417.cognitiveservices.azure.com `
    --analyzer-id mortgage_package_studio_demo --allow-billable-calls
```

For a new uniquely named analyzer, add `--create`. The script refuses to
overwrite an existing analyzer. It uses the current resource defaults and does
not create Foundry resources or model deployments. It submits the PDF directly
using `:analyzeBinary`, saves the original response, and evaluates returned
segments locally. No training samples or ground-truth ranges are sent to this
analyzer. The resource is in Sweden Central; Content Understanding processing
location defaults to global for this synthetic demo, so region placement is not
a data-residency guarantee.

Reference: [Content Understanding classification and Studio workflow](https://learn.microsoft.com/en-us/azure/ai-services/content-understanding/how-to/classification-content-understanding-studio).

## Original Document Intelligence demo

**Status: deployed and successfully tested in Sweden Central.** The deployment created
`mortgage-demo-di-2sjw6ipq4d4ag` and `mortgage2sjw6ipq4d4ag` in
`rg-mortgage-classifier-demo`, including the private training container and
operator RBAC assignments. The user-approved storage policy-exclusion tag enabled
the experiment without enabling account keys or anonymous blob access.
Classifier `mortgage-demo-20261130002619-7386d7` was trained on 30 PDFs and tested
on the full 25-page held-out package with automatic splitting. **All nine document
instances and all eight internal boundaries were correct**, including the
adjacent bank-statement revisions and repeated W-2. Page-label accuracy, exact
document precision/recall, and boundary precision/recall were all 100%.
This is a result on simple synthetic data, not evidence of production accuracy.
Resources and training data persist until explicitly removed.

**Python implementation:** `mortgage_demo.py` now provides generation,
infrastructure deployment, Layout preprocessing, classifier training, inference,
evaluation, and original-PDF page copying. The original PowerShell scripts and
committed Azure results remain available as the initial implementation and evidence.

Actual service response, metrics, predicted ranges, and nine split PDFs are in
`demo\runs\b8721c94430848ee814090be7bf1358c`. Confidence ranged from 0.949 to
0.999; no pages were missing or overlapping. The table below remains the expected
ground truth; this run's predicted ranges matched it exactly.

## What this demonstrates

### Is this Foundry, and what does the classifier actually do?

The original classifier workflow uses **Azure Document Intelligence**, a Foundry Tools service, through its
Document Intelligence REST API. It is **not** a Foundry agent, Foundry project
workflow, Azure OpenAI call, or Content Understanding analyzer. There is no LLM
prompt or agent orchestration in this code.

The custom classifier is a supervised document model trained to recognize six
classes: `w2`, `bank_statement`, `pay_stub`, `tax_return`, `loan_application`, and
`insurance`. With `split=auto`, it also proposes the boundaries between document
instances, even when adjacent instances have the same class. It returns class
labels, confidence scores, and page numbers in `boundingRegions`; it does **not**
return separate PDF files or decide which revision is authoritative.

| Stage | What the code sends | Destination | What happens |
| --- | --- | --- | --- |
| Generate | Nothing uploaded | Local filesystem | Create 30 separate training PDFs and one held-out 25-page package |
| Upload training | Only the 30 training PDFs | Private Blob container | Organize samples under classifier and class prefixes |
| Prepare training | Each training PDF as base64 | Document Intelligence `prebuilt-layout` API | Obtain the complete Layout REST result |
| Save training features | Matching `.pdf.ocr.json` sidecars | Same Blob container | Make Layout results available for classifier training |
| Train | Class names and Blob source URLs/prefixes | Custom classifier build API | Service reads training data from Blob and learns the classes |
| Infer | **Full 25-page PDF as base64, directly** | Custom classifier analyze API with `split=auto` | Return document classes, confidence, and page ranges |
| Split | No further cloud request | Local Python `pypdf` | Copy the original pages into nine individual PDF files |
| Evaluate | No further cloud request | Local evaluator | Compare predicted labels and ranges with separate ground truth |

**The 25-page inference package is not uploaded to Blob by this demo.** Blob is
the training-data source. The original API path can also support document URLs,
but this implementation deliberately submits the local package directly.
Ground-truth ranges are never passed to the classifier.

A mortgage package does not need bookmarks or manually supplied document
boundaries for a custom classifier to propose document-instance page ranges.
This proof of concept learns six document types, detects separate instances,
and turns the returned ranges into individual synthetic PDFs. It does **not**
extract mortgage fields, choose the authoritative document revision, deduplicate
documents, or validate production-scale chunk stitching.

The intended workload is approximately 300 packages per month with 1,000 pages
per package. The experiment deliberately starts with a smaller, inspectable
package before testing representative customer data.

## Application architecture

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart TD
    subgraph LocalArch["Local Windows execution"]
        OperatorArch["Operator"]
        RunnerArch["Python mortgage demo"]
        ProvisionArch["Azure CLI and Bicep"]
        PackageArch["Held-out 25-page package"]
        TruthArch["Ground truth for evaluation only"]
        ResultsArch[("JSON, CSV, and split PDFs")]
    end
    subgraph AzureArch["Azure - Sweden Central"]
        IdentityArch["Microsoft Entra ID"]
        StorageArch[("Private Blob training container")]
        LayoutArch["Document Intelligence Layout"]
        ClassifierArch["Custom classifier with auto splitting"]
    end
    OperatorArch -->|"run and authorize"| RunnerArch
    RunnerArch -->|"provision resources and RBAC"| ProvisionArch
    ProvisionArch -->|"obtain token and delegation SAS"| IdentityArch
    ProvisionArch -->|"deploy"| StorageArch
    ProvisionArch -->|"deploy S0 resource"| LayoutArch
    ProvisionArch -->|"deploy S0 resource"| ClassifierArch
    RunnerArch -->|"training PDFs"| LayoutArch
    LayoutArch -->|"Layout REST results"| RunnerArch
    RunnerArch -->|"upload PDFs and OCR sidecars"| StorageArch
    StorageArch -->|"training data via SAS"| ClassifierArch
    PackageArch -->|"full PDF through local runner"| ClassifierArch
    ClassifierArch -->|"classes, confidence, page ranges"| RunnerArch
    TruthArch -->|"score predictions only"| RunnerArch
    RunnerArch -->|"save measured results"| ResultsArch
```

Layout and custom classification are API operations on the **same** Document
Intelligence S0 resource, not two separately deployed services. Requests are
made by the local runner; Azure does not host the Python application.
The Blob container is private despite using a reachable public network endpoint.

| Layer | Technology | Version or configuration | Purpose |
| --- | --- | --- | --- |
| Local orchestration | Python and pypdf | Python 3.10+, pypdf 6.x | Generate, train, evaluate, copy original PDF pages |
| Original implementation | PowerShell | Windows PowerShell 5.1 or PowerShell 7 | Retained reference workflow and initial Azure run |
| Provisioning | Azure CLI and Bicep | Local CLI installation | Deploy infrastructure and configure access |
| Document processing | Azure Document Intelligence | REST `2024-11-30`, S0 | Layout preprocessing and custom classification |
| Training storage | Azure Blob Storage | StorageV2, Standard LRS | PDFs and matching Layout JSON sidecars |
| Authentication | Microsoft Entra ID | Bearer token and user-delegation SAS | No account keys in the deployed workflow |
| Evaluation output | Local filesystem | PDF, JSON, CSV | Auditable predictions, metrics, and split documents |

There is no web frontend, application server, database, cache, or message broker.
Cloud resources hold training data and the classifier; the original mock package,
ground truth, and output files remain local.

## Component relationships and execution flow

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart LR
    subgraph EntryFlow["Entry point"]
        StartFlow["Python all command"]
    end
    subgraph PrepFlow["Preparation"]
        GenerateFlow["Generate synthetic fixtures"]
        TestFlow["Local unittest regression checks"]
        DeployFlow["Deploy Bicep through Azure CLI"]
    end
    subgraph TrainFlow["Python train and classify"]
        UploadFlow["Upload separate training PDFs"]
        LayoutFlow["Run Layout on every training PDF"]
        SidecarFlow["Upload matching PDF OCR JSON"]
        BuildFlow["Build and await classifier"]
        AnalyzeFlow["Analyze full package with split auto"]
    end
    subgraph OutputFlow["Evaluation"]
        MeasureFlow["Evaluate class and boundary predictions"]
        CoverageFlow["Require complete unique page coverage"]
        RenderFlow["Copy source pages with pypdf"]
        SaveFlow["Metrics, ranges, and split PDFs"]
        ReviewFlow["Flag low confidence or unknown classes"]
    end
    StartFlow --> GenerateFlow --> DeployFlow
    TestFlow -.->|"validate implementation separately"| StartFlow
    DeployFlow --> UploadFlow --> LayoutFlow --> SidecarFlow
    SidecarFlow --> BuildFlow --> AnalyzeFlow --> MeasureFlow
    MeasureFlow --> CoverageFlow --> RenderFlow --> SaveFlow
    MeasureFlow --> ReviewFlow
```

1. Generate 30 training PDFs and a separate 25-page package. Only the evaluator
   reads the package's ground truth.
2. Run local fixture and mocked API regression checks separately with `unittest`.
3. Deploy S0 Document Intelligence, storage, its private container, and operator
   RBAC. Obtain an Entra token and a short-lived user-delegation SAS in memory.
4. For every training PDF, upload the PDF, run `prebuilt-layout`, and upload the
   full REST result as a matching `.pdf.ocr.json` sidecar. Train using class prefixes.
5. Submit the full held-out PDF with REST `split=auto`, poll for completion, and
   persist the original service response.
6. Score labels, exact document ranges, and internal boundaries. Save metrics even
   when coverage is invalid, but refuse to produce split PDFs for missing or
   overlapping pages. Otherwise copy original PDF pages and mark review cases.

| Component | Responsibility |
| --- | --- |
| `mortgage_demo.py` | Python CLI with `generate`, `deploy`, `run`, `evaluate`, and `all` commands |
| `test_mortgage_demo.py` | Python regressions for training sidecars, API submission, boundaries, and PDF copying |
| `requirements.txt` | pypdf dependency; HTTP and orchestration use the Python standard library |
| `Start-Demo.ps1` | End-to-end entry point with explicit deployment and billing consent |
| `New-MockPackage.ps1` | Generate deterministic synthetic training data, package, and truth |
| `Deploy-Infrastructure.ps1` | Deploy Bicep, configure RBAC, tokens, and user-delegation SAS |
| `Invoke-ClassifierExperiment.ps1` | Upload data, run Layout, train, classify, and poll operations |
| `Measure-ClassifierResult.ps1` | Save scores and predicted ranges; render safe synthetic subsets |
| `MortgageDemo.ps1` | Shared fixture generation, PDF writing, and boundary scoring helpers |
| `Test-Demo.ps1` | Local regression checks, including mandatory Layout sidecars |
| `infra\main.bicep` | Cloud resources, scoped operator roles, and synthetic-storage exception |
| `infra\main.bicepparam` | Editable Sweden Central deployment parameters |

## Repository contents

The repository includes the code, infrastructure, the reviewed mock package,
ground truth, and **the original and Python Azure runs**. Training PDFs are generated
locally rather than duplicated in Git; all future run directories and temporary
test fixtures are ignored.

| Deliverable | Location |
| --- | --- |
| Unbookmarked mock package | [25-page PDF](demo/mortgage-package.pdf) |
| Expected document ranges | [Ground truth](demo/ground-truth.json) |
| Measured metrics | [metrics.json](demo/runs/b8721c94430848ee814090be7bf1358c/metrics.json) |
| Predicted classes and boundaries | [predicted-documents.csv](demo/runs/b8721c94430848ee814090be7bf1358c/predicted-documents.csv) |
| Original service response | [azure-response.json](demo/runs/b8721c94430848ee814090be7bf1358c/azure-response.json) |
| Run metadata | [run-info.json](demo/runs/b8721c94430848ee814090be7bf1358c/run-info.json) |
| Nine individual synthetic documents | [Split PDFs](demo/runs/b8721c94430848ee814090be7bf1358c/split-487c9a80990c4920bec8eeb5e933479f) |
| Python live-run metrics | [Python metrics](demo/runs/3a3e082c9e134292a6110bd93fbd8c4d/metrics.json) |
| Python live-run response | [Python Azure response](demo/runs/3a3e082c9e134292a6110bd93fbd8c4d/azure-response.json) |
| Original pages copied by Python | [Python split PDFs](demo/runs/3a3e082c9e134292a6110bd93fbd8c4d/split-7d00bf29fe9945f4885a494cad68f427) |

## Mock package

`demo\mortgage-package.pdf` is a 25-page, unbookmarked PDF with nine document
instances across six classes. It has no separators, embedded labels, or
package-wide page numbers. All identities and amounts are fictitious; every
page is visibly marked as synthetic. Forms are illustrative, not official forms.

| Pages | Expected document | Challenge |
| --- | --- | --- |
| 1 | W-2 | Single-page form |
| 2-5 | Bank statement | Multi-page document |
| 6-9 | Revised bank statement | Adjacent same-class instance, same account/period |
| 10-11 | Pay stub | Earlier period |
| 12-16 | Tax return | Different schedules within one document |
| 17-20 | Loan application | Continuation pages with different headings |
| 21-22 | Insurance declarations | Additional document type |
| 23-24 | Pay stub | Later period |
| 25 | W-2 | Exact duplicate of page 1 |

`demo\training` contains five separate samples for each class: 30 PDFs, 90 pages.
Training and package borrowers/amounts are different. The synthetic layouts are
deliberately simple; five samples is a service minimum, not evidence of adequate
real-world training. Use representative, authorized lender documents for a
production pilot, including scans, varied institutions, mixed schedules,
unseen types, blank pages, and partially missing documents.

## Run locally

Install Python 3.10 or later. Azure CLI is needed for deployment and CLI-based
Entra authentication, but not for fixture generation or offline evaluation.

```powershell
# Clone first if you are not already in the project directory.
git clone https://github.com/sriaishwarya1709/doc-int-custom-classifier.git
Set-Location .\doc-int-custom-classifier

python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r .\requirements.txt
python .\mortgage_demo.py generate
python -m unittest -v test_mortgage_demo
```

The Python tests make no Azure calls and incur no Azure charges. The generator
creates searchable digital PDFs, not scanned images. It reproduces the same
fixture design as the initial PowerShell implementation.

The original dependency-free PowerShell workflow is still available:

```powershell
.\New-MockPackage.ps1
.\Test-Demo.ps1
```

Both local test suites validate the harness, not production classifier accuracy.

## Run the Python Azure workflow

### Visual browser demo using the deployed classifier

This repository now includes a **local browser demo**. It is not Document
Intelligence Studio, and it does not require a new Foundry resource or model
deployment. Python verifies the existing classifier at startup, then serves
the page on localhost. Azure credentials remain server-side.

After installing dependencies and signing in with Azure CLI:

```powershell
.\.venv\Scripts\python.exe .\demo_server.py `
    --subscription YOUR-SUBSCRIPTION-ID `
    --endpoint https://YOUR-RESOURCE.cognitiveservices.azure.com `
    --classifier-id YOUR-CLASSIFIER-ID --allow-billable-calls
```

Open **http://localhost:8765**, select **Use 25-page sample**, inspect the PDF
preview, and click **Analyze with Azure (billable)**. Show the nine predicted
document ranges, especially the adjacent bank statements at pages 2-5 and 6-9.
Download the split PDFs as a ZIP, predicted ranges as CSV, or the original Azure
response as JSON. You may also choose a different synthetic PDF.

The browser workflow does not use ground truth or claim an accuracy percentage.
It checks that every original page is covered exactly once before creating split
downloads, and flags low-confidence or unknown classes for review. Missing or
overlapping pages block splitting while still displaying the returned ranges.

Uploads and results persist locally under `demo\ui-runs`, ignored by Git.
This demo binds only to localhost, permits uploads only from its own page, accepts
PDFs up to 20 MB and 2,000 pages, and allows one analysis at a time. Use synthetic
data only; this is not an authenticated multi-user production application.
Closing the browser does not cancel a submitted Azure analysis. Stop the server
with Ctrl+C. Unit tests: `python -m unittest -v test_mortgage_demo test_demo_server`.

### Command-line workflow

Sign in with `az login` and choose the authorized subscription. The `all` command
generates the data, deploys the existing Bicep, prepares Layout training features,
trains a new classifier, classifies the package, and copies the predicted pages.
It does not automatically run the unit tests.

```powershell
python .\mortgage_demo.py all --subscription YOUR-SUBSCRIPTION-ID `
    --resource-group rg-mortgage-classifier-demo --location swedencentral `
    --allow-resource-creation --allow-billable-calls
```

To use the already-trained classifier without rebuilding or reprocessing training:

```powershell
python .\mortgage_demo.py run --subscription YOUR-SUBSCRIPTION-ID `
    --endpoint https://YOUR-RESOURCE.cognitiveservices.azure.com `
    --classifier-id YOUR-CLASSIFIER-ID --existing-classifier --allow-billable-calls
```

Without `--subscription`, Python accepts `DI_ENDPOINT` and `DI_ACCESS_TOKEN`
(or an existing resource's `DI_KEY`). Training also requires
`DI_TRAINING_CONTAINER_SAS`. With `--subscription`, Python obtains and refreshes
the Entra access token using Azure CLI, ignoring any unrelated environment token.
The Bicep deployment's returned SAS stays in the `all` process; `deploy` alone
does not write credentials to disk or set variables in the parent shell.

Evaluate the committed original Azure response offline and split the original
PDF using Python:

```powershell
python .\mortgage_demo.py evaluate `
    --response .\demo\runs\b8721c94430848ee814090be7bf1358c\azure-response.json `
    --output .\demo\python-offline-evaluation
```

## Train and classify on Azure

### Provision everything with Bicep

`infra\main.bicep` deploys an S0 Document Intelligence resource, an HTTPS-only
Standard LRS storage account, and a private training container. Resource names
are deterministic per resource group/prefix. Outputs contain no credentials.
`infra\main.bicepparam` contains editable example parameters for direct Bicep use.

Install [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli-windows)
and sign in with `az login`. Choose an authorized subscription and resource group;
the signed-in user needs resource creation and role-assignment permissions
(for example, Owner on the target resource group, plus resource-group creation
permission if it does not exist). The template assigns Cognitive Services User
on Document Intelligence and Storage Blob Data Contributor on the training storage
account to that operator. Register `Microsoft.CognitiveServices`
and `Microsoft.Storage` in the subscription if required. Azure CLI installs Bicep
on first use; `az bicep install` can also install it explicitly.

```powershell
# Generate fixtures, check the harness, provision infra, train, classify, evaluate.
.\Start-Demo.ps1 -SubscriptionId 'YOUR-SUBSCRIPTION-ID' `
    -ResourceGroupName 'rg-mortgage-classifier-demo' -Location 'swedencentral' `
    -AllowResourceCreation -AllowBillableCalls

# Alternatively, provision/configure only, then invoke the experiment separately.
.\Deploy-Infrastructure.ps1 -SubscriptionId 'YOUR-SUBSCRIPTION-ID' `
    -ResourceGroupName 'rg-mortgage-classifier-demo' -AllowResourceCreation
.\Invoke-ClassifierExperiment.ps1 -AllowBillableCalls

# Non-mutating infrastructure preview; the resource group must already exist.
.\Deploy-Infrastructure.ps1 -SubscriptionId 'YOUR-SUBSCRIPTION-ID' `
    -ResourceGroupName 'rg-mortgage-classifier-demo' -Preview
```

The deployment script explicitly scopes all Azure commands to the supplied
subscription without changing your active subscription. It obtains an Entra
access token and generates a two-hour user-delegation training-container SAS in
memory, setting `DI_ENDPOINT`, `DI_ACCESS_TOKEN`, and
`DI_TRAINING_CONTAINER_SAS` in the **current PowerShell process**. Account keys
are disabled by Bicep and never requested. Do not run it in a
separate PowerShell window if you want to reuse those variables.

This is **demo infrastructure, not a production mortgage-data security baseline**.
Anonymous blob access and shared-key authentication are disabled. The template
requests public network endpoints, with Entra/user-delegation SAS authentication,
so the local uploader and hosted classifier can fetch training data. Subscription
policy can override that network setting, as it did in this deployment.
Use synthetic data only. Production design needs approved identity/RBAC,
private networking with supported service access, secrets management, audit
logging, retention, data residency, and authorization for borrower information.
Storage has seven-day blob soft delete, so deleted blobs may still incur storage
charges during retention. The scripts do not delete resource groups or any
existing resources automatically. Use a dedicated demo group and remove only
the demo resources after reviewing their contents.

The training storage resource carries the user-approved `SecurityControl: Ignore`
tag. The deployed management-group network policy explicitly supports this
resource-level exclusion. It applies only to this synthetic demo storage account,
not to the resource group or subscription. Entra authentication, disabled account
keys, HTTPS-only access, and the private container remain enabled. The exclusion
may also affect other policies that recognize the tag; do not reuse it for
production borrower data without security approval.

If storage public networking is still disabled, the script stops without
attempting training. The tag is specific to this environment, not a universal
Azure exception. No policy assignments or definitions are modified.

### Use existing infrastructure

Use an existing **S0 Document Intelligence** resource and existing private Blob
Storage container. The free tier analyzes only the first two pages, so it cannot
validate this experiment. Configure these variables securely in the same local
PowerShell process; do not save secrets in source files or paste them into chat:

| Variable | Value |
| --- | --- |
| `DI_ENDPOINT` | Resource root URL, e.g. `https://RESOURCE.cognitiveservices.azure.com` |
| `DI_ACCESS_TOKEN` | Entra token for `https://cognitiveservices.azure.com`, kept in memory; refresh before expiry |
| `DI_KEY` | Optional fallback for an existing key-enabled resource; not used by deployed infra |
| `DI_TRAINING_CONTAINER_SAS` | HTTPS container URL with short-lived read/list/create/write user-delegation SAS |

The script prefers Entra tokens and supports keys only for existing key-enabled
resources. It supports public Azure resource endpoint hostnames, not
sovereign-cloud endpoints or private custom hostnames.

```powershell
.\Invoke-ClassifierExperiment.ps1 -AllowBillableCalls
# Reuse the trained classifier without re-uploading or rebuilding:
.\Invoke-ClassifierExperiment.ps1 -ClassifierId 'YOUR-CLASSIFIER-ID' `
    -UseExistingClassifier -AllowBillableCalls
```

The script uploads only synthetic training PDFs under a unique prefix, runs
`prebuilt-layout` on each training PDF, and uploads its complete REST result as
`sample-XX.pdf.ocr.json` alongside the PDF. These Layout results are required for
API classifier training and incur separate Layout processing charges (90 pages
for this dataset). It then builds a
classifier, and submits the **entire 25-page package** without supplying its
ground-truth ranges. API version is `2024-11-30`. The REST query parameter is
`split=auto` (the SDK option is called `splitMode`). Default splitting is `none`;
page-by-page classification alone does not solve document-instance boundaries.

User approval of billable calls was obtained, but actual spending requires the
resource configuration above. The classification script itself does not provision
resources; infrastructure creation requires the explicit deployment command.
The script creates a classifier and training blobs; they persist after the run.
Remove the specific demo classifier and its corresponding blob prefix in Azure
when finished. A timed-out client does not cancel a running Azure operation.

## Demonstrate actual results

The committed original Azure run detected these document instances:

| Pages | Predicted class | Confidence |
| --- | --- | --- |
| 1 | W-2 | 0.949 |
| 2-5 | Bank statement | 0.999 |
| 6-9 | Bank statement revision | 0.999 |
| 10-11 | Pay stub | 0.971 |
| 12-16 | Tax return | 0.999 |
| 17-20 | Loan application | 0.999 |
| 21-22 | Insurance | 0.994 |
| 23-24 | Pay stub | 0.974 |
| 25 | Repeated W-2 | 0.949 |

"Revision" and "repeated" describe the fixtures; the model's actual class labels
were `bank_statement` and `w2`, not revision or duplicate labels.

| Metric | Measured result |
| --- | --- |
| Page-label accuracy | 25 of 25 pages correct |
| Exact document precision and recall | 9 of 9 predicted and expected instances matched |
| Boundary precision and recall | 8 of 8 internal boundaries matched |
| Missing or overlapping pages | None |
| Review flags at the illustrative 0.8 threshold | None |

**Python live validation:** Python also submitted the full 25-page PDF directly
to the existing Azure classifier and detected the same nine instances and eight
boundaries, with 100% label and exact-boundary metrics. This run reused the
previously trained model rather than retraining it. Python training preprocessing
and request construction are additionally covered by mocked regression tests.
Its original-page split outputs are committed under
`demo\runs\3a3e082c9e134292a6110bd93fbd8c4d`.

Each successful run writes a separate directory under `demo\runs` containing:

- `azure-response.json`: original succeeded service response.
- `run-info.json`: endpoint, classifier ID, API version, split mode, completion time.
- `predicted-documents.csv`: predicted classes, ranges, confidences, review flags.
- `metrics.json`: page-label accuracy, exact document precision/recall,
  boundary precision/recall, missing pages, and overlaps.
- `split-*\`: PDFs copied from the original source by Python using **predicted** ranges
  (or rendered from synthetic page content by the original PowerShell version).

The **Python** splitter copies the original page objects using `pypdf`, including
page content and page-level annotations, rather than reconstructing pages from
extracted text. Document-level features such as digital signatures, bookmarks,
forms, and attachments require separate preservation policies before use on
customer PDFs. The original **PowerShell** renderer only reproduces the generated
demo pages; the committed first-run split PDFs were produced by that renderer.

The evaluator never merges adjacent documents just because their classes match.
A merged eight-page bank statement can score 100% page-label accuracy while
failing document-boundary metrics. Every page must appear exactly once before
any split output is created. Low confidence (default `< 0.8`) and unrecognized
classes are flagged for review. This threshold is illustrative, not calibrated.
High-confidence mistakes and unseen document types can still occur; this is not
an open-set classifier and the six classes do not provide a universal "other".

For this tiny clean demo, inspect all nine predicted ranges and require exact
agreement with the table before calling it a successful segmentation proof of
concept. Do not infer production accuracy from this synthetic result.

Splitting and deduplication are separate tasks. The classifier is not expected
to decide which statement revision is authoritative. Preserve every instance;
compare normalized text/fields or page hashes afterward and apply a documented
version-selection policy with human review.

## Scale and cost implications

300 packages/month x 1,000 pages = **300,000 pages/month**. Classification has its
own meter; it does not require running custom field extraction on every page.
If the regional classification price is `C` per 1,000 pages, classification alone
is approximately **300 x C per month**. Additional extraction on fraction `f` of
pages at price `E` per 1,000 pages adds approximately **300 x f x E**. Include
training where applicable, training-data Layout preprocessing (90 pages per demo
build), storage, transfer, retries, overlaps, and review.
Current pricing is region/contract-dependent; no dollar quote is claimed here.

Document Intelligence currently documents up to 2,000 pages and 500 MB per paid
PDF/TIFF request. A 1,000-page package may fit if its byte size does; page count
alone is not a reason to pre-split. Verify resource tier and current limits.
A Blob URL avoids embedding bytes but **does not bypass service size limits**.

If a package exceeds limits, split into size-safe chunks with page-offset
tracking and overlap. Classification can propose boundaries within chunks, but
chunk-edge reconciliation is a separate untested step: do not concatenate runs
of the same class across edges. Adjacent same-type instances may be distinct.
Use overlap evidence, account/period identifiers, layout continuity, and review.
This 25-page experiment does not validate 1,000-page scale or chunk stitching.

Content Understanding has now been tested separately on this synthetic package,
as described above. Its size constraints and analyzer/model pricing still need
an equivalent representative pilot before making a production cost or accuracy
comparison.

## Troubleshooting and cleanup

| Symptom | Action |
| --- | --- |
| `az` is not found | Install Azure CLI or add its existing `wbin` folder to this PowerShell process's `PATH` |
| Resource creation or role assignment denied | Verify the chosen subscription, account, and deployment permissions |
| Storage public network access disabled | Check whether the environment supports the approved exception tag; otherwise use an approved private-network design |
| User-delegation SAS creation fails | Verify Storage Blob Data Contributor access, network access, and RBAC propagation |
| `TrainingContentMissing` | Verify that every PDF has its matching complete Layout REST `.ocr.json` result under the class prefix |
| Token or SAS expired | Rerun the deployment/configuration script in the same process to refresh credentials |
| Missing or overlapping predicted pages | Inspect saved metrics and response; no split PDFs are produced |
| Polling times out | Check the Azure operation before resubmitting; a client timeout does not cancel it |

No scripts delete cloud resources automatically. Remove only the demo classifier
and its training-blob prefixes, or reviewed resources in the dedicated demo
resource group, when finished. Failed experiments can leave uploaded training
data behind. Blob soft delete retains deleted content for seven days.
Local future results are ignored by Git; do not commit access tokens, SAS URLs,
account keys, or real borrower documents.

## Sources

- [Custom classification and splitting](https://learn.microsoft.com/en-us/azure/ai-services/document-intelligence/train/custom-classifier?view=doc-intel-4.0.0)
- [Document Intelligence service limits](https://learn.microsoft.com/en-us/azure/ai-services/document-intelligence/service-limits?view=doc-intel-4.0.0)
- [Build classifier REST API](https://learn.microsoft.com/en-us/rest/api/aiservices/document-classifiers/build-classifier?view=rest-aiservices-v4.0%20%282024-11-30%29)
- [Classify document REST API](https://learn.microsoft.com/en-us/rest/api/aiservices/document-classifiers/classify-document?view=rest-aiservices-v4.0%20%282024-11-30%29)
- [Regional Document Intelligence pricing](https://azure.microsoft.com/en-us/pricing/details/document-intelligence/)
