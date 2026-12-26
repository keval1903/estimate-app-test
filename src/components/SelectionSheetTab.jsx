import { useState, useRef, forwardRef, useImperativeHandle, useEffect } from 'react'
import { supabase } from '../lib/supabase'
import PerspectiveCropper from './PerspectiveCropper'
import { applyPerspectiveCrop } from '../lib/perspectiveCrop'
import 'react-image-crop/dist/ReactCrop.css' // We can keep it if other places use it, or just leave it
import { useEditor, EditorContent } from '@tiptap/react'
import StarterKit from '@tiptap/starter-kit'
import Image from '@tiptap/extension-image'
import Underline from '@tiptap/extension-underline'
import { usePlatform } from '../context/PlatformContext'
import { isFuzzyMatch, rankByMatch } from '../lib/searchUtils'

// Helper to compress image
function compressImage(file, maxWidth = 1200) {
  return new Promise((resolve) => {
    const reader = new FileReader()
    reader.onload = (e) => {
      const img = new window.Image()
      img.onload = () => {
        const canvas = document.createElement('canvas')
        let width = img.width
        let height = img.height

        if (width > maxWidth) {
          height = Math.round((height * maxWidth) / width)
          width = maxWidth
        }

        canvas.width = width
        canvas.height = height
        const ctx = canvas.getContext('2d')
        ctx.drawImage(img, 0, 0, width, height)
        
        canvas.toBlob((blob) => {
          resolve(new File([blob], file.name, { type: 'image/jpeg', lastModified: Date.now() }))
        }, 'image/jpeg', 0.7)
      }
      img.src = e.target.result
    }
    reader.readAsDataURL(file)
  })
}

const ROOM_TYPES = [
  'LIVING ROOM',
  'MAIN DOOR',
  'TV UNIT',
  'SHOE RACK',
  'ENTRANCE FOYER',
  'KITCHEN',
  'MASTER ROOM',
  'PARENTS ROOM',
  'KIDS ROOM',
  'GUEST ROOM'
]

const SelectionSheetTab = forwardRef(({ initialContent, tableData, clientName, siteName, partyName, isEditing, onUpdate, onTableUpdate }, ref) => {
  const fileInputRef = useRef(null)
  const cameraInputRef = useRef(null)
  const imgRef = useRef(null)
  
  const [cropSrc, setCropSrc] = useState(null)
  const [cropperRef, setCropperRef] = useState(null)
  const [uploadingCrop, setUploadingCrop] = useState(false)
  const [fileNameForCrop, setFileNameForCrop] = useState('')
  const [exporting, setExporting] = useState(null)
  const [activeRoomDropdown, setActiveRoomDropdown] = useState(null)
  const [highlightedDropdownIndex, setHighlightedDropdownIndex] = useState(-1)
  
  const { activePlatform } = usePlatform()
  const [products, setProducts] = useState([])
  const [activeSheetCodeDropdown, setActiveSheetCodeDropdown] = useState(null)
  const [highlightedSheetCodeIndex, setHighlightedSheetCodeIndex] = useState(-1)

  // Room list: show every room when the box is opened; filter only once the user types.
  const [roomTyped, setRoomTyped] = useState(false)
  const roomOptions = value => (roomTyped && value)
    ? ROOM_TYPES.filter(rt => rt.toLowerCase().includes(value.toLowerCase()))
    : ROOM_TYPES
  const roomCloseTimer = useRef(null)
  function openRoomDropdown(i) {
    clearTimeout(roomCloseTimer.current)
    setRoomTyped(false)
    setActiveRoomDropdown(i)
    setHighlightedDropdownIndex(-1)
  }

  useEffect(() => {
    async function loadProducts() {
      if (!activePlatform) return
      try {
        // Every product (Supabase returns at most 1000 rows per request).
        const rawData = []
        for (let from = 0; ; from += 1000) {
          const { data, error } = await supabase.from('products')
            .select('id, product_name, product_code, in_laminea, in_ccai, in_dc, in_phs')
            .order('product_name').order('id').range(from, from + 999)
          if (error) throw error
          rawData.push(...(data || []))
          if (!data || data.length < 1000) break
        }
        let altCodes = []
        if (activePlatform === 'laminea') {
          let from = 0
          const limit = 1000
          while (true) {
            const { data, error } = await supabase
              .from('laminea_product_codes')
              .select('id, product_id, alternative_code, laminea_code_groups(is_active)')
              .eq('is_active', true)
              .order('id')
              .range(from, from + limit - 1)
            if (error || !data || data.length === 0) break
            altCodes.push(...data)
            if (data.length < limit) break
            from += limit
          }
        }
        
        const mapped = rawData.filter(p => p[`in_${activePlatform}`] === true)
        let options = [...mapped]
        if (activePlatform === 'laminea' && altCodes.length > 0) {
          altCodes.forEach(alt => {
            if (alt.laminea_code_groups && alt.laminea_code_groups.is_active === false) return
            const actualProduct = mapped.find(p => p.id === alt.product_id)
            if (actualProduct) {
               options.push({
                 ...actualProduct,
                 display_label: `${alt.alternative_code} (${actualProduct.product_code || actualProduct.product_name})`,
                 search_code: alt.alternative_code,
                 mapping_id: alt.id
               })
            }
          })
        }
        setProducts(options)
      } catch (err) {}
    }
    loadProducts()
  }, [activePlatform])

  const editor = useEditor({
    extensions: [
      StarterKit,
      Image.configure({
        inline: false,
        allowBase64: true,
        HTMLAttributes: {
          style: 'max-width: 100%; height: auto; border-radius: 8px; margin: 10px 0;',
        },
      }),
      Underline,
    ],
    content: initialContent || '',
    editable: isEditing,
    editorProps: {
      attributes: {
        class: 'tiptap-editor',
        style: 'min-height: 300px; outline: none;'
      },
      handlePaste: (view, event) => {
        if (!isEditing) return false
        const items = (event.clipboardData || event.originalEvent?.clipboardData)?.items
        if (!items) return false
        for (let index in items) {
          const item = items[index]
          if (item.kind === 'file' && item.type.startsWith('image/')) {
            event.preventDefault()
            const blob = item.getAsFile()
            startCropping(blob)
            return true
          }
        }
        return false
      }
    },
    onUpdate: ({ editor }) => {
      if (onUpdate) onUpdate(editor.getHTML())
    }
  })

  const currentTableData = tableData && tableData.length > 0 ? tableData : [
    { roomType: '', sheetCode: '', remark: '', qty: '' },
    { roomType: '', sheetCode: '', remark: '', qty: '' },
    { roomType: '', sheetCode: '', remark: '', qty: '' }
  ]

  function handleTableChange(index, field, value) {
    handleRowPatch(index, { [field]: value })
  }

  function handleRowPatch(index, patch) {
    const newData = [...currentTableData]
    newData[index] = { ...newData[index], ...patch }
    if (onTableUpdate) onTableUpdate(newData)
  }

  function handleAddRow() {
    const newData = [...currentTableData, { roomType: '', sheetCode: '', remark: '', qty: '' }]
    if (onTableUpdate) onTableUpdate(newData)
  }

  // The table scrolls sideways, which cuts off anything hanging below it. Make room under
  // the table while a list is open near the bottom, so the last rows show their list too.
  const rowsBelow = active => active === null ? Infinity : currentTableData.length - 1 - active
  const listSpace = rowsBelow(activeSheetCodeDropdown) < 6 ? 280 : rowsBelow(activeRoomDropdown) < 4 ? 170 : 0

  const isTableEmpty = currentTableData.every(row => !row.roomType && !row.sheetCode && !row.remark && !row.qty)

  useEffect(() => {
    if (editor && editor.isEditable !== isEditing) {
      editor.setEditable(isEditing)
    }
  }, [isEditing, editor])

  useEffect(() => {
    if (editor && initialContent && editor.isEmpty) {
      editor.commands.setContent(initialContent)
    }
  }, [initialContent, editor])

  useImperativeHandle(ref, () => ({
    getHTML: () => {
      return editor ? editor.getHTML() : ''
    },
    resetContent: (html) => {
      if (editor) editor.commands.setContent(html || '')
    }
  }))

  async function processAndInsertImage(file) {
    if (!file.type.startsWith('image/')) return

    try {
      const compressedFile = await compressImage(file)
      const fileName = `${Date.now()}-${Math.random().toString(36).substring(7)}.jpg`
      const { error: uploadError } = await supabase.storage
        .from('selection_images')
        .upload(fileName, compressedFile, { contentType: 'image/jpeg' })
        
      if (uploadError) throw uploadError
      
      const { data: publicData } = supabase.storage
        .from('selection_images')
        .getPublicUrl(fileName)
        
      if (editor && !editor.isDestroyed) {
        editor.chain().focus().setImage({ src: publicData.publicUrl }).run()
      }
      
    } catch (e) {
      alert('Error uploading image: ' + e.message)
    }
  }

  async function handleDownloadSelectedImage() {
    if (!editor) return
    const src = editor.getAttributes('image').src
    if (!src) return
    try {
      const res = await fetch(src)
      const blob = await res.blob()
      const url = URL.createObjectURL(blob)
      const a = document.createElement('a')
      a.href = url
      a.download = `Selection_Image_${Date.now()}.jpg`
      a.click()
      URL.revokeObjectURL(url)
    } catch (e) {
      alert('Could not download image. ' + e.message)
    }
  }

  async function handleCopySelectedImage() {
    if (!editor) return
    const src = editor.getAttributes('image').src
    if (!src) return
    try {
      const res = await fetch(src)
      const blob = await res.blob()
      await navigator.clipboard.write([
        new ClipboardItem({ [blob.type]: blob })
      ])
      // Just briefly flash something? or alert
      const btn = document.getElementById('btn-copy-img')
      if (btn) {
        const oldText = btn.innerText
        btn.innerText = 'Copied!'
        setTimeout(() => btn.innerText = oldText, 2000)
      }
    } catch (e) {
      alert('Could not copy image. ' + e.message)
    }
  }

  function handleDeleteSelectedImage() {
    if (editor) {
      editor.chain().focus().deleteSelection().run()
    }
  }

  function handleFileChange(e) {
    const file = e.target.files[0]
    if (file) {
      startCropping(file)
    }
    e.target.value = ''
  }

  function startCropping(file) {
    if (!file.type.startsWith('image/')) return
    setCropperRef(null)
    setFileNameForCrop(file.name)
    const reader = new FileReader()
    reader.addEventListener('load', () => setCropSrc(reader.result?.toString() || ''))
    reader.readAsDataURL(file)
  }

  function rotateImage(degrees) {
    if (!cropSrc) return
    const image = new window.Image()
    image.onload = () => {
      const canvas = document.createElement('canvas')
      
      if (Math.abs(degrees) % 180 !== 0) {
        canvas.width = image.naturalHeight
        canvas.height = image.naturalWidth
      } else {
        canvas.width = image.naturalWidth
        canvas.height = image.naturalHeight
      }
      
      const ctx = canvas.getContext('2d')
      ctx.translate(canvas.width / 2, canvas.height / 2)
      ctx.rotate((degrees * Math.PI) / 180)
      ctx.drawImage(image, -image.naturalWidth / 2, -image.naturalHeight / 2)
      
      setCropSrc(canvas.toDataURL('image/jpeg', 1.0))
      setCropperRef(null)
    }
    image.src = cropSrc
  }

  async function finishCropping() {
    if (!cropperRef) return
    setUploadingCrop(true)
    
    try {
      const img = cropperRef.getImageElement()
      const corners = cropperRef.getCorners()
      
      const blob = await applyPerspectiveCrop(img, corners)
      const croppedFile = new File([blob], fileNameForCrop, { type: 'image/jpeg' })
      await processAndInsertImage(croppedFile)
        
      setCropSrc(null)
      setUploadingCrop(false)
      
    } catch (e) {
      alert('Error cropping: ' + e.message)
      setUploadingCrop(false)
    }
  }

  async function skipCropping() {
    if (!cropSrc) return
    setUploadingCrop(true)
    try {
      const res = await fetch(cropSrc)
      const blob = await res.blob()
      const file = new File([blob], fileNameForCrop, { type: blob.type })
      await processAndInsertImage(file)
      
      setCropSrc(null)
      setUploadingCrop(false)
    } catch (e) {
      alert('Error: ' + e.message)
      setUploadingCrop(false)
    }
  }

  async function generatePDF() {
    const { default: html2canvas } = await import('html2canvas')
    const { default: jsPDF } = await import('jspdf')

    const contentEl = document.querySelector('.selection-sheet-pdf-container')
    if (!contentEl) throw new Error('Content not found')

    const canvas = await html2canvas(contentEl, {
      scale: 2,
      useCORS: true,
      logging: false,
      onclone: (clonedDoc) => {
        const el = clonedDoc.querySelector('.selection-sheet-pdf-container')
        if (el) {
          el.style.width = '763px'
          el.style.maxWidth = 'none'
          el.style.fontSize = '16px'
          el.style.lineHeight = '1.6'
          el.style.padding = '24px'
          el.style.background = '#fff'
          el.style.boxSizing = 'border-box'

          // Remove all buttons (like 'Add Row' or formatting toolbar) from the PDF
          const buttons = el.querySelectorAll('button')
          buttons.forEach(btn => btn.remove())

          // Hide the table entirely if it's completely empty
          if (isTableEmpty) {
            const tableWrapper = el.querySelector('.selection-sheet-table-wrapper')
            if (tableWrapper) tableWrapper.style.display = 'none'
          }

          // Adjust inputs in cloned DOM to just show text (no borders) for cleaner PDF table
          const inputs = el.querySelectorAll('input, select')
          inputs.forEach(input => {
            const span = clonedDoc.createElement('span')
            span.textContent = input.value || (input.options ? input.options[input.selectedIndex]?.text : '') || ''
            if (!span.textContent.trim()) {
              span.style.display = 'inline-block'
              span.style.minHeight = '1.5em'
              span.style.width = '100%'
            }
            input.parentNode.replaceChild(span, input)
          })

          // Ensure any existing empty spans in view mode also don't collapse
          const spans = el.querySelectorAll('td span')
          spans.forEach(span => {
            if (!span.textContent.trim()) {
              span.style.display = 'inline-block'
              span.style.minHeight = '1.5em'
              span.style.width = '100%'
            }
          })

          // Inject custom header for PDF
          const headerDiv = clonedDoc.createElement('div')
          headerDiv.style.borderBottom = '2px solid #e2e8f0'
          headerDiv.style.paddingBottom = '16px'
          headerDiv.style.marginBottom = '24px'
          headerDiv.style.fontFamily = 'system-ui, -apple-system, sans-serif'
          
          const title = clonedDoc.createElement('h1')
          title.style.margin = '0 0 8px 0'
          title.style.fontSize = '24px'
          title.style.color = '#1e293b'
          
          let headerText = clientName || 'Selection Sheet'
          if (siteName) {
            headerText += ' - ' + siteName
          }
          title.innerText = headerText
          headerDiv.appendChild(title)

          if (partyName) {
            const party = clonedDoc.createElement('div')
            party.style.fontSize = '18px'
            party.style.color = '#475569'
            party.innerHTML = '<strong>Client Name:</strong> ' + partyName
            headerDiv.appendChild(party)
          }

          el.insertBefore(headerDiv, el.firstChild)
        }
      }
    })

    const imgData = canvas.toDataURL('image/jpeg', 0.95)
    const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4' })
    const pdfW = pdf.internal.pageSize.getWidth()
    const pdfH = pdf.internal.pageSize.getHeight()
    
    const margin = 10
    const drawW = pdfW - (margin * 2)
    const imgProps = pdf.getImageProperties(imgData)
    const imgRatio = imgProps.width / imgProps.height
    let drawH = drawW / imgRatio
    
    let heightLeft = drawH
    let position = 0
    let pageCount = 0

    while (heightLeft > 0) {
      if (pageCount > 0) pdf.addPage()
      pdf.addImage(imgData, 'JPEG', margin, margin + position, drawW, drawH)
      heightLeft -= (pdfH - margin * 2)
      position -= (pdfH - margin * 2)
      pageCount++
    }

    return pdf
  }

  async function handleSavePDF() {
    setExporting('pdf')
    try {
      const pdf = await generatePDF()
      pdf.save(`Selection_Sheet_${clientName || 'Untitled'}.pdf`)
    } catch (e) {
      alert('Error generating PDF: ' + e.message)
    } finally {
      setExporting(null)
    }
  }

  async function handleShare() {
    setExporting('share')
    try {
      const pdf = await generatePDF()
      const pdfBlob = pdf.output('blob')
      const file = new File([pdfBlob], `Selection_Sheet_${clientName || 'Untitled'}.pdf`, { type: 'application/pdf' })
      
      let canShareFiles = navigator.canShare && navigator.canShare({ files: [file] })
      
      if (canShareFiles) {
        await navigator.share({
          files: [file],
          title: `Selection Sheet - ${clientName || 'Untitled'}`,
          text: `Selection sheet for ${clientName || 'Untitled'}`
        })
      } else {
        const link = document.createElement('a')
        link.download = file.name
        link.href = URL.createObjectURL(file)
        link.click()
        setTimeout(() => URL.revokeObjectURL(link.href), 1000)
        alert('Direct sharing requires HTTPS. The PDF has been downloaded instead so you can share it manually.')
      }
    } catch (e) {
      alert('Error sharing: ' + e.message)
    } finally {
      setExporting(null)
    }
  }

  return (
    <div style={{ display: 'flex', flexDirection: 'column', flex: 1, minHeight: '500px' }}>
      <div style={{ padding: '0.5rem', display: 'flex', justifyContent: 'flex-end', gap: '0.5rem', background: '#f8fafc', borderBottom: '1px solid var(--border-light)' }}>
        <button className="btn btn-ghost" onClick={handleSavePDF} disabled={exporting === 'pdf'} title="Export PDF" style={{ padding: '0.4rem' }}>
          {exporting === 'pdf' ? '⏳' : '📄 PDF'}
        </button>
        <button className="btn btn-ghost" onClick={handleShare} disabled={exporting === 'share'} title="Share PDF" style={{ padding: '0.4rem' }}>
          {exporting === 'share' ? '⏳' : '📤 Share'}
        </button>
      </div>

      {isEditing && (
        <div style={{ 
          padding: '0.5rem 1rem', 
          display: 'flex', 
          gap: '0.5rem', 
          background: 'var(--surface-color)',
          borderBottom: '1px solid var(--border-light)',
          flexShrink: 0,
          flexWrap: 'wrap'
        }}>
          <button className={`btn btn-ghost ${editor?.isActive('bold') ? 'is-active' : ''}`} onClick={() => editor?.chain().focus().toggleBold().run()} title="Bold"><b>B</b></button>
          <button className={`btn btn-ghost ${editor?.isActive('italic') ? 'is-active' : ''}`} onClick={() => editor?.chain().focus().toggleItalic().run()} title="Italic"><i>I</i></button>
          <button className={`btn btn-ghost ${editor?.isActive('underline') ? 'is-active' : ''}`} onClick={() => editor?.chain().focus().toggleUnderline().run()} title="Underline"><u>U</u></button>
          <button className={`btn btn-ghost ${editor?.isActive('bulletList') ? 'is-active' : ''}`} onClick={() => editor?.chain().focus().toggleBulletList().run()} title="Bullet List">• List</button>
          <div style={{ width: '1px', background: 'var(--border-light)', margin: '0 0.5rem' }}></div>
          <button className="btn btn-ghost" onClick={() => fileInputRef.current.click()} title="Insert Image">🖼️ Image</button>
          <button className="btn btn-ghost" onClick={() => cameraInputRef.current.click()} title="Take Photo">📷 Photo</button>
          <input type="file" ref={fileInputRef} style={{ display: 'none' }} accept="image/*" onChange={handleFileChange} />
          <input type="file" ref={cameraInputRef} style={{ display: 'none' }} accept="image/*" capture="environment" onChange={handleFileChange} />
        </div>
      )}

      <div className="selection-sheet-pdf-container" style={{ flex: 1, overflowY: 'auto', background: '#fff', border: '1px solid var(--border-light)', display: 'flex', flexDirection: 'column' }}>
        
        {/* The Structured Table */}
        {(!isTableEmpty || isEditing) && (
          <div className="selection-sheet-table-wrapper" style={{ padding: `1rem 1rem ${listSpace}px 1rem`, overflowX: 'auto', flexShrink: 0 }}>
            <table style={{ width: '100%', minWidth: '550px', borderCollapse: 'collapse', marginBottom: '1rem', border: '1px solid #e2e8f0' }}>
            <thead>
              <tr style={{ background: '#f8fafc', borderBottom: '2px solid #e2e8f0' }}>
                <th style={{ padding: '0.75rem', textAlign: 'left', borderRight: '1px solid #e2e8f0', width: '25%' }}>Room Type</th>
                <th style={{ padding: '0.75rem', textAlign: 'left', borderRight: '1px solid #e2e8f0', width: '30%' }}>Sheet Code</th>
                <th style={{ padding: '0.75rem', textAlign: 'left', borderRight: '1px solid #e2e8f0', width: '35%' }}>Remark</th>
                <th style={{ padding: '0.75rem', textAlign: 'left', width: '10%' }}>Qty</th>
              </tr>
            </thead>
            <tbody>
              {currentTableData.map((row, i) => (
                <tr key={i} style={{ borderBottom: '1px solid #e2e8f0' }}>
                  <td style={{ padding: '0.5rem', borderRight: '1px solid #e2e8f0', position: 'relative' }}>
                    {isEditing ? (
                      <div style={{ position: 'relative' }}>
                        <input 
                          type="text" 
                          autoComplete="off"
                          value={row.roomType} 
                          onChange={e => {
                            handleTableChange(i, 'roomType', e.target.value)
                            setRoomTyped(true)
                            setActiveRoomDropdown(i)
                            setHighlightedDropdownIndex(-1)
                          }}
                          onFocus={() => openRoomDropdown(i)}
                          // Tapping a box that is already selected gives no focus event, so open it here too.
                          onClick={() => { if (activeRoomDropdown !== i) openRoomDropdown(i) }}
                          // Close only this row's list, never one just opened in another row.
                          onBlur={() => {
                            roomCloseTimer.current = setTimeout(() => setActiveRoomDropdown(cur => cur === i ? null : cur), 200)
                          }}
                          onKeyDown={(e) => {
                            if (activeRoomDropdown !== i) return
                            const options = roomOptions(row.roomType)
                            
                            if (e.key === 'Escape') {
                              setActiveRoomDropdown(null)
                              e.stopPropagation()
                            } else if (e.key === 'ArrowDown') {
                              e.preventDefault()
                              setHighlightedDropdownIndex(prev => prev < options.length - 1 ? prev + 1 : prev)
                            } else if (e.key === 'ArrowUp') {
                              e.preventDefault()
                              setHighlightedDropdownIndex(prev => prev > 0 ? prev - 1 : 0)
                            } else if (e.key === 'Enter') {
                              e.preventDefault() // prevent jumping to next field immediately
                              if (highlightedDropdownIndex >= 0 && highlightedDropdownIndex < options.length) {
                                handleTableChange(i, 'roomType', options[highlightedDropdownIndex])
                              } else if (options.length > 0 && (roomTyped || !row.roomType)) {
                                handleTableChange(i, 'roomType', options[0])
                              }
                              setActiveRoomDropdown(null)
                            }
                          }}
                          style={{ width: '100%', padding: '0.4rem', border: '1px solid #cbd5e1', borderRadius: '4px', boxSizing: 'border-box' }}
                          placeholder="Select or type..."
                        />
                        {activeRoomDropdown === i && roomOptions(row.roomType).length > 0 && (
                          <div style={{
                            position: 'absolute', top: '100%', left: 0,
                            minWidth: '100%', width: 'max-content',
                            background: 'white', border: '1px solid #cbd5e1',
                            borderRadius: 4, zIndex: 50, maxHeight: 150, overflowY: 'auto',
                            boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', marginTop: 4
                          }}>
                            {roomOptions(row.roomType).map((rt, optIdx) => (
                                <div 
                                  key={rt} 
                                  style={{ 
                                    padding: '0.5rem 0.75rem', cursor: 'pointer', borderBottom: '1px solid #f1f5f9', fontSize: '0.85rem',
                                    background: highlightedDropdownIndex === optIdx ? '#f8fafc' : 'transparent',
                                    whiteSpace: 'nowrap'
                                  }}
                                  onMouseDown={(e) => {
                                    e.preventDefault();
                                    handleTableChange(i, 'roomType', rt);
                                    setActiveRoomDropdown(null);
                                  }}
                                  onMouseEnter={() => setHighlightedDropdownIndex(optIdx)}
                                >
                                  {rt}
                                </div>
                            ))}
                          </div>
                        )}
                      </div>
                    ) : (
                      <span>{row.roomType}</span>
                    )}
                  </td>
                  <td style={{ padding: '0.5rem', borderRight: '1px solid #e2e8f0', position: 'relative' }}>
                    {isEditing ? (
                      <div style={{ position: 'relative' }}>
                        <textarea
                          rows={1}
                          value={row.sheetCode} 
                          // Grows to show long product names in full (wraps instead of cutting off).
                          ref={el => { if (el) { el.style.height = 'auto'; el.style.height = el.scrollHeight + 'px' } }}
                          onKeyDown={e => { if (e.key === 'Enter') e.preventDefault() }}
                          onChange={e => {
                            // Typed by hand: no longer linked to a picked product.
                            handleRowPatch(i, { sheetCode: e.target.value, productId: null, mappingId: null });
                            if (e.target.value.trim()) setActiveSheetCodeDropdown(i);
                            else setActiveSheetCodeDropdown(null);
                          }}
                          onFocus={() => {
                            if (row.sheetCode.trim()) setActiveSheetCodeDropdown(i);
                          }}
                          onClick={() => {
                            if (row.sheetCode.trim() && activeSheetCodeDropdown !== i) setActiveSheetCodeDropdown(i);
                          }}
                          onBlur={() => setTimeout(() => setActiveSheetCodeDropdown(cur => cur === i ? null : cur), 200)}
                          style={{ width: '100%', padding: '0.4rem', border: '1px solid #cbd5e1', borderRadius: '4px', boxSizing: 'border-box', resize: 'none', overflow: 'hidden', font: 'inherit', lineHeight: 1.3, display: 'block' }}
                          placeholder="Sheet Code"
                        />
                        {activeSheetCodeDropdown === i && row.sheetCode.trim() && (
                          <div style={{ 
                            position: 'absolute', top: '100%', left: 0,
                            minWidth: '100%', width: 'max-content', maxWidth: 'min(420px, 90vw)',
                            background: 'white', border: '1px solid #cbd5e1',
                            borderRadius: 4, zIndex: 50, maxHeight: 260, overflowY: 'auto',
                            boxShadow: '0 4px 6px -1px rgba(0,0,0,0.1)', marginTop: 4
                          }}>
                            {(() => {
                              const q = row.sheetCode.trim().toLowerCase()
                              const qNoSpace = q.replace(/\s+/g, '')
                              const searchTerms = q.split(/\s+/)
                              
                              const results = rankByMatch(products.filter(p => {
                                const pName = (p.display_label || p.product_name).toLowerCase()
                                const matchesAllTerms = searchTerms.every(term => pName.includes(term))
                                return pName.includes(q) ||
                                       pName.replace(/\s+/g, '').includes(qNoSpace) ||
                                       matchesAllTerms ||
                                       isFuzzyMatch(qNoSpace, pName)
                              }), q, p => p.display_label || p.product_name).slice(0, 10)
                              
                              if (results.length === 0) return null
                              
                              return results.map((p, optIdx) => (
                                <div 
                                  key={optIdx} 
                                  style={{ 
                                    padding: '0.5rem 0.75rem', cursor: 'pointer', borderBottom: '1px solid #f1f5f9', fontSize: '0.85rem',
                                    background: highlightedSheetCodeIndex === optIdx ? '#f8fafc' : 'transparent',
                                    whiteSpace: 'normal', wordBreak: 'break-word', lineHeight: 1.3
                                  }}
                                  onMouseDown={(e) => {
                                    e.preventDefault();
                                    const codeToSet = p.search_code || p.product_name || p.product_code;
                                    // Remember exactly which product / alternative code was picked,
                                    // so Convert to Quotation links the right product.
                                    handleRowPatch(i, { sheetCode: codeToSet, productId: p.id, mappingId: p.mapping_id || null });
                                    setActiveSheetCodeDropdown(null);
                                  }}
                                  onMouseEnter={() => setHighlightedSheetCodeIndex(optIdx)}
                                >
                                  {p.display_label || p.product_name}
                                </div>
                              ))
                            })()}
                          </div>
                        )}
                      </div>
                    ) : (
                      <span>{row.sheetCode}</span>
                    )}
                  </td>
                  <td style={{ padding: '0.5rem', borderRight: '1px solid #e2e8f0' }}>
                    {isEditing ? (
                      <input 
                        type="text" 
                        value={row.remark} 
                        onChange={e => handleTableChange(i, 'remark', e.target.value)}
                        style={{ width: '100%', padding: '0.4rem', border: '1px solid #cbd5e1', borderRadius: '4px', boxSizing: 'border-box' }}
                        placeholder="Remark"
                      />
                    ) : (
                      <span>{row.remark}</span>
                    )}
                  </td>
                  <td style={{ padding: '0.5rem' }}>
                    {isEditing ? (
                      <input 
                        type="number" 
                        value={row.qty} 
                        onChange={e => handleTableChange(i, 'qty', e.target.value)}
                        style={{ width: '100%', padding: '0.4rem', border: '1px solid #cbd5e1', borderRadius: '4px', boxSizing: 'border-box' }}
                        placeholder="Qty"
                      />
                    ) : (
                      <span>{row.qty}</span>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {isEditing && (
            <button className="btn btn-ghost" onClick={handleAddRow} style={{ padding: '0.25rem 0.5rem', fontSize: '0.85rem' }}>
              + Add Row
            </button>
          )}
        </div>
        )}

        {/* The Rich Text Editor */}
        <div style={{ position: 'relative', flex: 1, display: 'flex', flexDirection: 'column' }}>
          {/* Image Floating Menu is currently disabled due to Tiptap export issue */}
          <EditorContent editor={editor} className="tiptap-wrapper" />
        </div>
      </div>

      <style>{`
        .tiptap-wrapper {
          flex: 1;
          display: flex;
          flex-direction: column;
        }
        .tiptap-editor {
          padding: 1rem;
          flex: 1;
          outline: none;
          font-size: 1rem;
          line-height: 1.5;
          cursor: text;
        }
        .tiptap-editor p.is-editor-empty:first-child::before {
          content: 'Start typing your notes or paste an image here...';
          color: var(--text-light);
          pointer-events: none;
          float: left;
          height: 0;
        }
        .tiptap-editor ul {
          padding-left: 1.5rem;
          margin: 0.5rem 0;
        }
        .tiptap-editor li {
          margin-bottom: 0.25rem;
        }
      `}</style>
      
      {cropSrc && (
        <div style={{
          position: 'fixed', top: 0, left: 0, right: 0, bottom: 0,
          background: 'rgba(0,0,0,0.9)', zIndex: 9999,
          display: 'flex', flexDirection: 'column'
        }}>
          <div style={{ flex: 1, display: 'flex', alignItems: 'center', justifyContent: 'center', overflow: 'auto', padding: '1rem' }}>
            <PerspectiveCropper 
              src={cropSrc} 
              onComplete={setCropperRef}
            />
          </div>
          <div style={{ padding: '0.5rem 1rem', background: '#333', display: 'flex', gap: '1rem', justifyContent: 'center', flexShrink: 0, width: '100%' }}>
             <button className="btn btn-ghost" style={{ color: '#fff', fontSize: '0.9rem' }} onClick={() => rotateImage(-90)}>↺ Rotate Left</button>
             <button className="btn btn-ghost" style={{ color: '#fff', fontSize: '0.9rem' }} onClick={() => rotateImage(90)}>↻ Rotate Right</button>
          </div>
          <div style={{ padding: '1rem', background: '#222', display: 'flex', justifyContent: 'space-between', flexShrink: 0, width: '100%' }}>
            <button className="btn btn-ghost" style={{ color: '#aaa' }} onClick={() => { setCropperRef(null); setCropSrc(null); }}>Cancel</button>
            <div style={{ display: 'flex', gap: '0.5rem' }}>
              <button className="btn btn-ghost" style={{ color: '#fff', border: '1px solid #555' }} onClick={skipCropping} disabled={uploadingCrop}>Skip</button>
              <button className="btn btn-primary" onClick={finishCropping} disabled={uploadingCrop}>{uploadingCrop ? 'Uploading...' : 'Confirm Crop'}</button>
            </div>
          </div>
        </div>
      )}
    </div>
  )
})

export default SelectionSheetTab
