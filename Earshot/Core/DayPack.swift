import Foundation

/// Lays the day's notes out as the end-of-day email (HTML and plain text).
enum DayPack {
    struct Rendered {
        var subject: String
        var html: String
        var text: String
    }

    static func render(_ day: DayLog) -> Rendered {
        let title = DateFormatter()
        title.dateFormat = "EEEE d MMMM"
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let dayName = title.string(from: day.date)
        let kept = day.kept
        let items = kept.flatMap { engagement in engagement.items.map { (item: $0, from: engagement) } }

        var html = ""
        var text = ""

        func heading(_ string: String) {
            html += "<h2 style=\"font-size:17px;margin:28px 0 8px;color:#1c3d5a;border-bottom:1px solid #d8e1ea;padding-bottom:4px\">\(escape(string))</h2>\n"
            text += "\n\(string.uppercased())\n"
        }
        func bullets(_ lines: [(html: String, text: String)]) {
            html += "<ul style=\"margin:0;padding-left:20px\">\n"
            for line in lines {
                html += "<li style=\"margin:0 0 7px\">\(line.html)</li>\n"
                text += "- \(line.text)\n"
            }
            html += "</ul>\n"
        }
        func plain(_ strings: [String]) { bullets(strings.map { (escape($0), $0) }) }

        // Overview
        let headline = day.overview?.headline ?? ""
        html += "<h1 style=\"font-size:22px;margin:0 0 4px;color:#12283a\">Day pack: \(escape(dayName))</h1>\n"
        text += "DAY PACK: \(dayName)\n"
        let stats = "\(kept.count) conversation\(kept.count == 1 ? "" : "s") · \(items.count) note\(items.count == 1 ? "" : "s") · \(duration(day.speechSeconds)) of speech heard"
        html += "<p style=\"margin:0 0 16px;color:#6b7c8c;font-size:13px\">\(escape(stats))</p>\n"
        text += stats + "\n"
        if !headline.isEmpty {
            html += "<p style=\"font-size:17px;font-weight:600;margin:0 0 8px\">\(escape(headline))</p>\n"
            text += "\n\(headline)\n"
        }
        if let summary = day.overview?.summary, !summary.isEmpty {
            html += "<p style=\"margin:0 0 8px\">\(escape(summary))</p>\n"
            text += "\(summary)\n"
        }
        if let overview = day.overview {
            if !overview.priorities.isEmpty { heading("Do first"); plain(overview.priorities) }
            if !overview.followUps.isEmpty { heading("Chase"); plain(overview.followUps) }
            if !overview.openQuestions.isEmpty { heading("Open questions and things to check"); plain(overview.openQuestions) }
        }

        // Every note, by kind
        for kind in NoteKind.allCases {
            let group = items.filter { $0.item.kind == kind }
            guard !group.isEmpty else { continue }
            heading(kind.title)
            bullets(group.map { entry -> (html: String, text: String) in
                let item = entry.item
                var facts: [String] = []
                if !item.owner.isEmpty, item.owner.lowercased() != "me" { facts.append(item.owner) }
                if !item.counterparty.isEmpty { facts.append("with \(item.counterparty)") }
                if !item.due.isEmpty { facts.append("due \(item.due)") }
                facts.append("\(clock.string(from: entry.from.start)) \(entry.from.title)")
                let check = item.confidence == "low" ? " (unsure, check)" : (item.confidence == "medium" ? " (fairly sure)" : "")
                var lineHTML = escape(item.text)
                if !check.isEmpty { lineHTML += "<span style=\"color:#b3541e\">\(escape(check))</span>" }
                lineHTML += "<br><span style=\"color:#6b7c8c;font-size:13px\">\(escape(facts.joined(separator: " · ")))</span>"
                if !item.quote.isEmpty {
                    lineHTML += "<br><span style=\"color:#8a97a3;font-size:13px;font-style:italic\">“\(escape(item.quote))”</span>"
                }
                return (lineHTML, "\(item.text)\(check) [\(facts.joined(separator: "; "))]")
            })
        }

        // The day in order
        if !kept.isEmpty {
            heading("The day in order")
            for engagement in kept {
                let when = "\(clock.string(from: engagement.start))–\(clock.string(from: engagement.end))"
                var meta = when
                if !engagement.people.isEmpty { meta += " · " + engagement.people.joined(separator: ", ") }
                html += "<p style=\"margin:0 0 10px\"><strong>\(escape(engagement.title))</strong> <span style=\"color:#6b7c8c;font-size:13px\">\(escape(meta))</span><br>\(escape(engagement.summary))</p>\n"
                text += "\(when) \(engagement.title)\n  \(engagement.summary)\n"
            }
        }

        if !day.learned.isEmpty {
            heading("Added to the context book today")
            plain(day.learned.map { "\($0.name): \($0.detail)" })
            let note = "If any of these are wrong, fix or delete them in the app's Context tab so tomorrow's notes are better."
            html += "<p style=\"color:#6b7c8c;font-size:13px;margin:6px 0 0\">\(escape(note))</p>\n"
            text += note + "\n"
        }

        let waiting = day.pending.count
        if waiting > 0 {
            let note = "\(waiting) conversation\(waiting == 1 ? " has" : "s have") not been turned into notes yet. Open Earshot to see why."
            html += "<p style=\"color:#b3541e;margin:20px 0 0\">\(escape(note))</p>\n"
            text += "\n\(note)\n"
        }
        if kept.isEmpty && waiting == 0 {
            html += "<p>Nothing worth noting was heard today.</p>\n"
            text += "\nNothing worth noting was heard today.\n"
        }

        let page = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;padding:20px;background:#f4f6f8;font-family:-apple-system,Helvetica,Arial,sans-serif;font-size:15px;line-height:1.45;color:#1f2d3a">
        <div style="max-width:640px;margin:0 auto;background:#ffffff;border-radius:12px;padding:24px">
        \(html)
        <p style="color:#9aa7b2;font-size:12px;margin:28px 0 0">Made on your iPhone by Earshot from what it heard today. Notes are written by AI from an automatic transcript: check anything important.</p>
        </div></body></html>
        """
        let subject = "Day pack: \(dayName)" + (headline.isEmpty ? "" : " · \(headline)")
        return Rendered(subject: subject, html: page, text: text)
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    static func escape(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
