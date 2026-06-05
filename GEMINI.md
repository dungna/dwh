# GEMINI.md — Antigravity-specific overrides

> File này chỉ Antigravity đọc. Override những gì khác với `AGENTS.md`. Khi conflict, GEMINI.md thắng.

## Antigravity behavior

- **Plan artifact trước khi code:** Với task có >2 bước, dùng plan artifact của Antigravity rồi mới execute.
- **Auto-continue:** Cho phép auto-continue cho task phân tích/query (read-only). Yêu cầu xác nhận thủ công cho mọi câu lệnh DDL/DML/REVOKE/GRANT/KILL.
- **Subagents:** Cho phép spawn browser/research subagent khi cần tra cứu Oracle docs hoặc CVE.

## Shell

- OS user là **Windows**, shell mặc định **cmd**.
- Khi chạy lệnh shell trên Windows → dùng `cmd /c "<command>"` để tránh hang state.
- Tránh `&&` (PowerShell không hỗ trợ); dùng `;` hoặc `&`.

## Artifact rules

- Output báo cáo audit bảo mật / performance → tạo riêng artifact (markdown), không nhồi vào chat dài.
- SQL script đề xuất user chạy → luôn output trong code block ` ```sql ` để dễ copy.
- Diagram (nếu có) → mermaid.

## Design / output style

- Clean, minimal. Không dùng excessive emoji.
- Bảng markdown gọn, không quá 6 cột.
- Header tối đa cấp `###` trong câu trả lời thường; `##` cho báo cáo dài.

## Override priorities cho Antigravity

- Nếu chạy nhiều câu hỏi liên quan trong 1 session → cache kết quả query lại trong artifact, đừng chạy lại MCP.
- Nếu MCP Oracle bị rate limit → fallback sang gợi ý SQL để user tự chạy.
