---
description: Generate spec documentation as HTML file (docs/spec_yyyymmdd.html)
---

Generate a complete, readable HTML specification document from all specs in `openspec/specs/`.

**Steps**

1. **Read all spec files**
   
   Read the complete content of all markdown files under `openspec/specs/`:
   - `openspec/specs/index.md` - Main index
   - `openspec/specs/arch/**/*.md` - Architecture specs
   - `openspec/specs/local/**/*.md` - Local specs  
   - `openspec/specs/domain/**/*.md` - Domain specs

2. **Generate HTML document**

   Create `docs/spec_yyyymmdd.html` (use today's date in yyyymmdd format) with:
   
   **Style requirements:**
   - White background (`#ffffff`)
   - Clean, readable typography (system fonts, 16px base)
   - Proper heading hierarchy (h1-h4)
   - Code blocks with light gray background
   - Tables with borders and alternating row colors
   - Responsive layout, max-width 900px centered
   - Print-friendly styles
   
   **Content structure:**
   ```
   1. Title: "Hemory Specification Document"
   2. Generated date and version info
   3. Table of Contents (linked)
   4. Index content (from index.md)
   5. Architecture Specs section
      - global
      - iosapp
      - watchapp
      - router
      - worker
   6. Local Specs section (grouped by endpoint)
      - iosapp/
      - watchapp/
      - router/
      - worker/
   7. Domain Specs section (grouped by domain)
      - agent/
      - auth/
      - sync/
      - transcription/
      - voiceprint/
   ```


3. **Output confirmation**
   
- 生成白底的html
- 中文
- 保持良好认知负荷
- 有 toc
- 非常规范的 规格说明书文档样式

**Guardrails**
- Ensure `docs/` directory exists before creating file
- Use UTF-8 encoding
- All content must be self-contained (no external CSS/JS dependencies)
- Escape any HTML special characters in spec content
- 不允许生成脚本，直接大模型生成html
