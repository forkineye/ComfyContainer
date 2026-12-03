import { app } from '../../scripts/app.js'

const ALLOWED_HOSTS = new Set(['huggingface.co', 'civitai.com', 'civitai.red'])

const SCRIPT_NAME = 'comfycontainer.server-model-download'

function isAllowlistedHost(url) {
  try {
    return ALLOWED_HOSTS.has(new URL(url).hostname.toLowerCase())
  } catch {
    return false
  }
}

// ---- Tiny self-contained toast ---------------------------------------------
// The pinned frontend ships no public toast API for custom extensions
// (app.ui has no .toast), so the extension renders its own.
let toastHost = null
function toastContainer() {
  if (!toastHost || !toastHost.isConnected) {
    toastHost = document.createElement('div')
    toastHost.id = 'server-model-download-toasts'
    toastHost.style.cssText =
      'position:fixed;bottom:1rem;right:1rem;z-index:99999;' +
      'display:flex;flex-direction:column;gap:0.5rem;max-width:24rem;align-items:flex-end;'
    document.body.appendChild(toastHost)
  }
  return toastHost
}
function formatBytes(n) {
  if (n === null || n === undefined || !Number.isFinite(n)) return '?'
  if (n < 1024 * 1024) return `${Math.round(n / 1024)} KB`
  if (n < 1024 * 1024 * 1024) return `${(n / 1024 / 1024).toFixed(1)} MB`
  return `${(n / 1024 / 1024 / 1024).toFixed(2)} GB`
}

function dismissToast(el) {
  if (!el) return
  el.style.opacity = '0'
  setTimeout(() => el.remove(), 200)
}

function toast(message, kind = 'info', durationMs = 6000) {
  const el = document.createElement('div')
  el.setAttribute('role', 'status')
  el.style.cssText = [
    'padding:0.6rem 0.9rem',
    'border-radius:0.5rem',
    'box-shadow:0 2px 12px rgba(0,0,0,0.35)',
    'font:12px/1.4 sans-serif',
    'color:#fff',
    'background:' + (kind === 'error' ? '#b91c1c' : kind === 'success' ? '#166534' : '#1f2937'),
    'opacity:0',
    'transition:opacity 0.15s ease-in-out',
    'max-width:24rem',
  ].join(';')
  el.textContent = message
  toastContainer().appendChild(el)
  requestAnimationFrame(() => (el.style.opacity = '1'))
  if (durationMs > 0) {
    setTimeout(() => dismissToast(el), durationMs)
  }
  return el
}

function findDirectoryForFilename(filename) {
  const buttons = document.querySelectorAll(
    '[data-testid="missing-model-download"], [data-testid="missing-model-download-retry"]'
  )
  for (const btn of buttons) {
    const row = btn.closest('div')
    if (!row) continue
    const label = row.querySelector('[title]')
    const rowName = label ? label.getAttribute('title') : null
    if (rowName && rowName !== filename) continue
    // The metadata span ("<directory> · <size>") is the last text-2xs span in
    // the row; the earlier one is the reference-count badge.
    const small = row.querySelectorAll('span[class*="text-2xs"]')
    const meta = small[small.length - 1]
    if (!meta) continue
    const directory = (meta.textContent || '').trim().split(' · ')[0].trim()
    if (directory && directory !== 'Unknown' && !/[\s/\\]/.test(directory)) {
      return directory
    }
  }
  return null
}

async function pollJob(jobId, filename, directory, progressEl) {
  let consecutiveErrors = 0
  for (;;) {
    await new Promise((resolve) => setTimeout(resolve, 2000))
    let data
    try {
      const res = await fetch(`/server_model_download/status/${jobId}`)
      if (res.status === 404) {
        dismissToast(progressEl)
        toast(`Download of ${filename}: job expired on the server.`, 'error')
        return
      }
      if (!res.ok) {
        throw new Error(`status ${res.status}`)
      }
      data = await res.json()
      consecutiveErrors = 0
    } catch (err) {
      if (++consecutiveErrors >= 10) {
        dismissToast(progressEl)
        toast(`Download of ${filename}: lost contact with the server.`, 'error')
        return
      }
      continue
    }
    const received = data.received_bytes
    const total = data.total_bytes
    if (progressEl) {
      progressEl.textContent = total
        ? `Downloading ${filename}… ${formatBytes(received)} / ${formatBytes(total)}`
        : `Downloading ${filename}… ${formatBytes(received)}`
    }
    if (data.status === 'done') {
      dismissToast(progressEl)
      toast(`${filename} downloaded to models/${directory}/`, 'success')
      return
    }
    if (data.status === 'failed') {
      dismissToast(progressEl)
      toast(`Download of ${filename} failed: ${data.error || 'unknown error'}`, 'error')
      return
    }
  }
}

const trackedJobs = new Set()

function attachToJob(jobId, filename, directory) {
  if (trackedJobs.has(jobId)) return
  trackedJobs.add(jobId)
  const progressEl = toast(`Downloading ${filename}…`, 'info', 0)
  void pollJob(jobId, filename, directory, progressEl).finally(() => trackedJobs.delete(jobId))
}

async function showActiveDownloads() {
  let data
  try {
    const res = await fetch('/server_model_download/active')
    if (!res.ok) return
    data = await res.json()
  } catch {
    return
  }
  for (const job of data.jobs || []) {
    if (job.job_id && job.name) attachToJob(job.job_id, job.name, job.directory)
  }
}

async function startServerDownload(url, filename, directory) {
  let resp
  try {
    resp = await fetch('/server_model_download/download', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ url, name: filename, directory }),
    })
  } catch (err) {
    toast(`Download of ${filename}: could not reach the server.`, 'error')
    return
  }
  let data = {}
  try {
    data = await resp.json()
  } catch {
    // Non-JSON error page — fall through with a generic message.
  }
  if (!resp.ok) {
    if (data.job_id) {
      // Already downloading — attach to the in-flight job instead of erroring out.
      attachToJob(data.job_id, filename, directory)
      return
    }
    toast(`Download of ${filename}: ${data.error || `server error (${resp.status})`}`, 'error')
    return
  }
  if (!data.job_id) {
    toast(`Download of ${filename}: the server returned no job id.`, 'error')
    return
  }
  attachToJob(data.job_id, filename, directory)
}

const originalClick = HTMLAnchorElement.prototype.click

function maybeInterceptClick(anchor) {
  if (!anchor.hasAttribute('download')) return false
  if (!isAllowlistedHost(anchor.href)) return false

  const filename = anchor.download || anchor.getAttribute('download') || ''
  if (!filename) return false

  const directory = findDirectoryForFilename(filename)
  if (!directory) return false

  void startServerDownload(anchor.href, filename, directory)
  return true
}

HTMLAnchorElement.prototype.click = function (...args) {
  if (maybeInterceptClick(this)) return
  return originalClick.apply(this, args)
}

app.registerExtension({
  name: SCRIPT_NAME,
  setup() {
    // The anchor patch installed above is the only interception point the
    // compiled frontend offers (openUrlInNewTab creates a detached anchor and
    // clicks it); gated-repo links and non-allowlisted URLs pass through.
    showActiveDownloads()
  },
})
