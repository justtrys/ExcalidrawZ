import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
enum RuntimeTests {
    private static func drawingResponses(_ runtime: CodexRuntime) throws {
        let chart = "flowchart BT\n  A{通过？} --> B[\"借阅 / 归还<br/><b>Example</b>\"]"
        let response = "架构图：\r\n  ```Mermaid\r\n\(chart)\r\n  ```\r\n请核对。"
        let wire = CodexRuntime.WorksRequest(runtime:runtime,prompt:chart,imageCount:0,template:.drawing)
        precondition(wire.operation == "drawing" && wire.schema == CodexDiagram.schema)
        let text = try CodexRuntime.response(Data(response.utf8),template:.drawing)
        let raw = try CodexRuntime.response(Data(response.utf8),template:.blank)
        precondition(raw.message.utf8.elementsEqual(response.utf8) && raw.nodes.isEmpty)
        let wrapped = try CodexRuntime.response(JSONEncoder().encode(text),template:.drawing)
        precondition(text == wrapped)
        guard let parsed = CodexMermaid(wrapped.message) else { fatalError("missing chart") }
        let definition = try parsed.definition()
        precondition(parsed.summary == "架构图：\n请核对。" && parsed.source == chart)
        precondition(definition.contains("归还<br/>Example") && definition.contains("A{通过？}"))
        precondition(CodexMermaid("graph LR; A --> B") != nil)
        precondition(CodexMermaid("说明中提到 flowchart TD") == nil)
        precondition(CodexMermaid("```mermaid\nflowchart LR\nA --> B") == nil)
        precondition(CodexMermaid(response + "\n" + response) == nil)
        precondition(CodexMermaid("```js\n" + chart + "\n```") == nil)
        for forbidden in ["click A callback", "%%{init: {}}%%", "B[\"<img src=x>\"]", "A@{img: 'x'}",
                          "style A fill:url(x)", "click A \"https://example.invalid\""] {
            let input = CodexMermaid("graph LR\n A-->B\n"+forbidden)!
            precondition((try? input.definition()) == nil)
        }
        let example = CodexStyle.flow.exampleDiagram
        let json = String(decoding:try JSONEncoder().encode(example),as:UTF8.self)
        let fenced = "```json\n"+json+"\n```"
        let embedded = CodexDiagram(message:fenced,nodes:[],edges:[])
        for data in [Data(json.utf8),Data(fenced.utf8),try JSONEncoder().encode(embedded)] {
            let valid = try CodexRuntime.response(data,template:.drawing)
            precondition(valid == example)
        }
        let bad = #"{"message":"bad","nodes":[],"edges":[{"from":"a","to":"b","label":""}]}"#
        precondition((try? CodexRuntime.response(Data(bad.utf8),template:.drawing)) == nil)
        print("PASS blank drawing supports wrapped and direct Mermaid or JSON, preserves raw replies, blocks active markup")
    }

    private static func director(_ runtime: CodexRuntime) async throws {
        let plan = CodexDirector.example
        let encoded = try JSONEncoder().encode(plan)
        let result = try CodexRuntime.response(encoded,template:.director)
        let wrapped = try CodexRuntime.response(Data(("「预览」" + String(decoding:encoded,as:UTF8.self)).utf8),template:.director)
        precondition(result == wrapped && result.director == plan && result.layout == .flow)
        precondition(result.nodes.first(where:{ $0.id == "database" })?.column == 1)
        precondition(result.nodes.first(where:{ $0.id == "write" })?.column == 2)
        precondition(result.nodes.filter { $0.color == .green }.map(\.id) == [plan.focus])
        let ordinary = try CodexDiagram.decode(JSONEncoder().encode(result))
        precondition(ordinary.director == nil && ordinary.nodes == result.nodes)
        let history = [CodexRuntime.Turn(prompt:"NEVER-FORWARD",reply:ordinary)]
        let context = CodexDirector.Context(base:result,pinned:["query"],notes:["核对分支"])
        let body = try CodexRuntime.requestText(prompt:"请精简",history:history,selection:"选区参考",
            imageCount:1,selectionHasImage:true,template:.director,direction:"偏好",directing:context)
        for expected in ["请精简","选区参考","偏好","核对分支",plan.title,"\"preserve\":[\"query\"]"] {
            precondition(body.contains(expected))
        }
        precondition(!body.contains("NEVER-FORWARD"))
        let fresh = try CodexRuntime.requestText(prompt:"画一个新主题",history:history,selection:nil,
            imageCount:0,selectionHasImage:false,template:.director,direction:"")
        precondition(!fresh.contains(plan.title) && !fresh.contains("NEVER-FORWARD"))
        let wire = CodexRuntime.WorksRequest(runtime:runtime,prompt:body,imageCount:1,template:.director)
        precondition(wire.operation == "director" && wire.schema == CodexDirector.schema)
        let schema = try JSONSerialization.jsonObject(with:Data(CodexDirector.schema.utf8)) as! [String:Any]
        precondition((schema["required"] as? [String])?.contains("sections") == true)
        let serialized = String(decoding:encoded,as:UTF8.self)
        for malformed in [serialized.replacingOccurrences(of:"发起查询",with:"改写被固定的节点"),
                          serialized.replacingOccurrences(of:"\"focus\":\"hit\"",with:"\"focus\":\"absent\""),
                          serialized.replacingOccurrences(of:"\"id\":\"answer\"",with:"\"id\":\"hit\""),
                          serialized.replacingOccurrences(of:"\"from\":\"hit\"",with:"\"from\":\"absent\""),
                          serialized.replacingOccurrences(of:"\"sequence\"",with:"\"matrix\""),
                          String(repeating:"0",count:128001)] {
            precondition((try? CodexDirector.decode(Data(malformed.utf8),context:context)) == nil)
        }
        var edit = plan
        edit.focus = "database"
        let updated = try CodexDirector.compose(edit,context:context)
        precondition(updated.nodes.map(\.column) == result.nodes.map(\.column))
        precondition(CodexDirector.changes(from:plan,to:edit).count == 1)
        for relation in CodexDirector.Relation.allCases {
            let source = try CodexExplainer.example(relation.layout)
            let rows = Dictionary(grouping:source.nodes,by:\.row)
            let sections = rows.keys.sorted().map { r in
                CodexDirector.Section(name:"分组 \(r)",nodes:rows[r]!.sorted { $0.column < $1.column }.map {
                    CodexDirector.Item(id:$0.id,label:$0.label,detail:$0.detail ?? "",shape:$0.shape)
                })
            }
            let candidate = CodexDirector.Plan(title:source.title!,subtitle:source.subtitle!,message:"查看所选重点",
                relation:relation,focus:source.nodes[0].id,headers:relation == .matrix ? source.groups! : [],
                sections:sections,edges:source.edges)
            let graph = try CodexDirector.compose(candidate)
            let rendered = try await CodexExplainer.render(graph,palette:.studio)
            precondition(graph.layout == relation.layout && !rendered.roles.isEmpty)
            precondition(Set(rendered.roles.values).count == rendered.roles.count)
            precondition(graph.edges == source.edges && graph.nodes.count == source.nodes.count)
        }
        print("PASS director semantic contract, scope, spatial alignment, content pins, five compositions and emphasis")
    }

    private static func explainer(_ runtime: CodexRuntime) async throws {
        let args: (CodexTemplate) throws -> String = { template in
            try CodexRuntime.requestText(prompt:"TASK",history:[],selection:"REFERENCE",imageCount:0,
                                         selectionHasImage:false,template:template,direction:"DIRECTION")
        }
        let body = try args(.explainer)
        let rules = try CodexExplainer.rules()
        precondition(body.contains(rules) && body.contains("TASK") && body.contains("REFERENCE") && body.contains("DIRECTION"))
        for option in [CodexTemplate.blank,.drawing,.styled(.auto),.styled(.experiment)] {
            let other = try args(option)
            precondition(!other.contains(rules))
        }
        precondition(CodexTemplate(saved:"explainer") == .explainer && !CodexTemplate.explainer.isBlank)
        let wire = CodexRuntime.WorksRequest(runtime:runtime,prompt:body,imageCount:0,template:.explainer)
        precondition(wire.operation == "explainer" && wire.schema == CodexDiagram.schema)
        let code = CodexDiagram(message:"flowchart LR\nA-->B",nodes:[],edges:[])
        for data in [try JSONEncoder().encode(code),Data(code.message.utf8)] {
            let recovered = try CodexRuntime.response(data,template:.explainer)
            precondition(recovered.nodes.isEmpty && CodexMermaid(recovered.message) != nil)
        }
        for layout in CodexExplainer.layouts {
            let example = try CodexExplainer.example(layout)
            let trip = try CodexRuntime.response(JSONEncoder().encode(example),template:.explainer)
            precondition(trip == example && trip.layout == layout && !CodexExplainer.examplePrompt(layout).isEmpty)
            for palette in CodexPalette.allCases {
                let result = try await CodexExplainer.render(trip,palette:palette)
                let objects = try JSONSerialization.jsonObject(with:Data(result.elements.utf8)) as! [[String:Any]]
                precondition(result.warnings.isEmpty)
                precondition(objects.filter { $0["type"] as? String == "arrow" }.count == trip.edges.count)
                precondition(!objects.contains { $0["type"] as? String == "image" })
            }
        }
        var incorrect = try CodexExplainer.example(.timeline)
        incorrect.subtitle = ""
        let failed = try? await CodexExplainer.render(incorrect,palette:.studio)
        precondition(failed == nil)
        print("PASS technical explainer contract isolation, Works envelope, five native layouts, four palettes and missing measurement context guard")
    }

    private static func historyStore(in root: URL) throws {
        let folder = root.appendingPathComponent("History")
        let files = FileManager.default
        let file = "local:file:///never-store-the-filename.excalidraw"
        let first = CodexHistoryStore(document:file,folder:folder)
        let second = CodexHistoryStore(document:"library:other",folder:folder)
        let fresh = try first.state()
        precondition(fresh.saving && fresh.count == 0 && fresh.current == nil)
        let blank = try first.select(nil,from:fresh)
        precondition(blank == fresh && !files.fileExists(atPath:folder.path))
        precondition(!CodexHistoryStore.State().saving) // No file or permission attached.
        let turn = CodexHistoryTurn(id:UUID(),prompt:"缓存 100%_hit",model:"Test",route:"codex",template:"director",
            style:.auto,palette:"studio",local:false,omittedAttachments:true,reply:nil,mermaid:false,
            director:CodexDirector.example,board:UUID(),revision:1,parent:nil,pinned:["query"],changes:[],
            placement:nil,replacedBy:nil,resumed:false,searchText:"查库 SQL")
        let (state,header) = try first.save([turn],replacing:nil,from:fresh)
        let loaded = try CodexHistoryStore(document:file,folder:folder).load(header.id)
        let other = try second.state()
        precondition(state.current == header.id && state.count == 1 && loaded.turns.first?.director == CodexDirector.example)
        precondition(other.saving && other.count == 0 && (try? second.load(header.id)) == nil)
        try first.rename(header,to:"我的对话")
        for term in ["我的对话","%_hit","查库","sql"] {
            let result = try first.summaries(matching:term)
            precondition(result.count == 1 && result.first?.id == header.id)
        }
        for term in ["director","'+ OR 1=1","%xxx","omittedAttachments"] {
            let result = try first.summaries(matching:term)
            precondition(result.isEmpty)
        }
        let path = folder.appendingPathComponent("history.sqlite")
        let bytes = try Data(contentsOf:path)
        let access = try files.attributesOfItem(atPath:path.path)[.posixPermissions] as? NSNumber
        precondition(access?.intValue == 0o600 && bytes.range(of:Data("never-store-the-filename".utf8)) == nil)
        print("PASS history defaults on without an empty database, saves the first turn, and remains drawing-scoped and searchable")

        let otherWindow = CodexHistoryStore(document:"library:other",folder:folder)
        let beforeSwitch = try otherWindow.state()
        let temporary = try second.setSaving(false,from:other)
        let reopen = try CodexHistoryStore(document:"library:other",folder:folder).state()
        precondition(!temporary.saving && reopen == temporary && reopen.count == 0)
        precondition((try? otherWindow.save([turn],replacing:nil,from:beforeSwitch)) == nil)
        precondition((try? second.save([turn],replacing:nil,from:temporary)) == nil)
        try second.move(to:"library:renamed")
        let renamed = CodexHistoryStore(document:"library:renamed",folder:folder)
        let movedTemporary = try renamed.state()
        precondition(!movedTemporary.saving && movedTemporary.count == 0)
        let reenabled = try renamed.setSaving(true,from:movedTemporary)
        let intact = try first.state()
        precondition(reenabled.saving && reenabled.current == nil && reenabled.count == 0 && intact == state)
        print("PASS explicit temporary mode survives reopening and moves without any chats; stale writers cannot opt back in")

        let peer = CodexHistoryStore(document:file,folder:folder)
        let (modified,latest) = try peer.save([turn],replacing:header,from:state)
        precondition(latest.title == "我的对话" && (try? first.save([turn],replacing:header,from:state)) == nil)
        let disabled = try first.setSaving(false,from:modified)
        precondition(!disabled.saving && disabled.count == 1 && disabled.current == nil)
        let again = try first.setSaving(true,from:disabled)
        precondition(again.saving && again.current == nil && (try? peer.save([turn],replacing:latest,from:modified)) == nil)
        let removed = try first.delete(latest)
        precondition(removed.count == 0 && (try? peer.save([turn],replacing:latest,from:again)) == nil)
        let (_,new) = try first.save([turn],replacing:nil,from:removed)
        let (both,_) = try first.save([turn],replacing:nil,from:removed)
        let switched = try first.select(new.id,from:both)
        precondition(switched.current == new.id && switched.count == 2)
        try first.move(to:"moved")
        let moved = CodexHistoryStore(document:"moved",folder:folder)
        let oldState = try first.state(), newState = try moved.state()
        precondition(oldState.saving && oldState.current == nil && oldState.count == 0 && newState.current == new.id && newState.count == 2)
        let cleared = try moved.delete(nil)
        precondition(cleared.saving && cleared.count == 0 && cleared.current == nil)
        try moved.move(to:nil)
        let deleted = try moved.state()
        precondition(deleted.saving && deleted.current == nil && deleted.count == 0)
        print("PASS history protects against stale saves, disable and re-enable, deletion, switching, moves and clearing")

        let stamp = #"[["n1",{"label":"Never keep raw shapes","x":1,"y":2}]]"#
        let mark = CodexHistoryTurn.Placement(stamp:stamp,roles:["start":"n1"])!
        let disk = String(decoding:try JSONEncoder().encode(mark),as:UTF8.self)
        let reordered = #"[["n1",{"y":2,"x":1,"label":"Never keep raw shapes"}]]"#
        let edit = stamp.replacingOccurrences(of:"keep",with:"save")
        precondition(!disk.contains("raw shapes") && mark.locator == #"[["n1"]]"#)
        precondition(CodexHistoryTurn.Placement(stamp:reordered,roles:mark.roles) == mark && CodexHistoryTurn.Placement(stamp:edit,roles:mark.roles) != mark)
        precondition(CodexHistoryTurn.Placement(stamp:stamp,roles:["start":"missing"]) == nil)
        print("PASS history keeps only canvas identities and a content digest, independent of JSON key order")
    }

    @MainActor
    static func main() async throws {
        setbuf(stdout,nil)
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? files.removeItem(at:dir) }
        try historyStore(in:dir)
        let fake = dir.appendingPathComponent("mock codex")
        func install(_ code:String) throws {
            try Data(("#!/bin/sh\nset -eu\n"+code).utf8).write(to:fake)
            try files.setAttributes([.posixPermissions:0o700],ofItemAtPath:fake.path)
        }
        try install(#"""
        if [ "$1" = "--version" ]; then echo codex-test; exit; fi
        if [ "$1" = "login" ]; then echo 'Logged in'; exit; fi
        [ "$1" = exec ]
        flags=" $* "
        for required in '--ephemeral' '--ignore-user-config' '--sandbox read-only' '--disable shell_tool' \
            '--disable apps' '--disable hooks' '--disable multi_agent' '--disable plugins' \
            'web_search="disabled"' 'approval_policy="never"' '--model test-model' 'model_reasoning_effort="low"'; do
            case "$flags" in *" $required "*) ;; *) exit 3 ;; esac
        done
        case "$flags" in *current-request*|*selection-text*) exit 7 ;; esac
        while [ "$1" != --output-last-message ]; do shift; done
        prompt="$(cat)"
        case "$prompt" in *prior-question*selection-text*current-request*) ;; *) exit 4 ;; esac
        case "$prompt" in *excluded-old-turn*) exit 5 ;; esac
        printf '%s' '{"message":"你好","nodes":[],"edges":[]}' > "$2"
        """#)
        let runtime = CodexRuntime(executable:fake.path,model:"test-model",effort:"low")
        let version = try await runtime.check()
        precondition(version == "codex-test")
        let prior = CodexRuntime.Turn(prompt:"prior-question",reply:CodexDiagram(message:"previous",nodes:[],edges:[]))
        var oldest = prior
        oldest.prompt = "excluded-old-turn"
        let answer = try await runtime.generate(prompt:"current-request",history:[oldest] + Array(repeating:prior,count:6),
                                                selection:"selection-text")
        precondition(answer.message == "你好" && answer.nodes.isEmpty)
        print("PASS CLI path with spaces, login, restricted flags, stdin, selection and six-turn limit")

        // Byte-for-byte comparison at stdin, including indentation, decomposed
        // Unicode, leading/trailing blank lines, and code that looks like JSON.
        let wire = dir.appendingPathComponent("wire")
        try install(#"""
        flags=" $* "
        case "$flags" in *--output-schema*|*wire-test*|*hidden-setting*) exit 3 ;; esac
        for required in '--sandbox read-only' '--ephemeral' '--disable shell_tool' '--disable plugins' '--disable hooks'; do
            case "$flags" in *" $required "*) ;; *) exit 4 ;; esac
        done
        while [ "$1" != --output-last-message ]; do shift; done
        cat > "\#(wire.path)"
        printf '%s' '{"message":"literal","nodes":[],"edges":[]}' > "$2"
        """#)
        let originalText = " \n  wire-test: e\u{301}，中文 🧭\n\t{\"a\": [1,2]}\r\n  "
        let rawReply = try await runtime.generate(prompt:originalText,history:[prior],selection:nil,
                                                   template:.blank,direction:"hidden-setting")
        let wireData = try Data(contentsOf:wire)
        precondition(wireData == Data(originalText.utf8))
        precondition(rawReply.nodes.isEmpty && rawReply.message == #"{"message":"literal","nodes":[],"edges":[]}"#)
        let selectedJSON = #"[{"type":"rectangle","text":"草稿"}]"#
        _ = try await runtime.generate(prompt:originalText,history:[prior],selection:selectedJSON,
                                       template:.blank,direction:"hidden-setting")
        let selectionData = try Data(contentsOf:wire)
        precondition(selectionData == Data((originalText + "\n\n" + selectedJSON).utf8))
        precondition(CodexTemplate.original("", selection:selectedJSON) == selectedJSON)
        let rawBody = try CodexRuntime.requestText(prompt:"",history:[prior],selection:nil,
                                                   imageCount:1,selectionHasImage:false,
                                                   template:.blank,direction:"hidden-setting")
        precondition(rawBody.isEmpty)
        precondition(CodexTemplate.blank.prompt("", hasAttachments:true).isEmpty)
        precondition(CodexTemplate.blank.prompt("", hasAttachments:false).isEmpty)
        precondition(CodexTemplate.drawing.prompt(originalText,hasAttachments:true).utf8.elementsEqual(originalText.utf8))
        let drawBody = try CodexRuntime.requestText(prompt:originalText,history:[prior],selection:nil,
                                                    imageCount:0,selectionHasImage:false,template:.drawing,
                                                    direction:"hidden-setting")
        precondition(drawBody.contains("response schema") && drawBody.hasSuffix(originalText))
        for excluded in ["hidden-setting","prior-question","Choose layout","Selected style","Visual preferences"] {
            precondition(!drawBody.contains(excluded))
        }
        let worksWire = CodexRuntime.WorksRequest(runtime:runtime,prompt:originalText,imageCount:1,template:.blank)
        let fields = try JSONSerialization.jsonObject(with:JSONEncoder().encode(worksWire)) as! [String:Any]
        precondition(fields["schema"] == nil && fields["operation"] as? String == "verbatim")
        precondition((fields["prompt"] as! String).utf8.elementsEqual(originalText.utf8))
        let structured = CodexRuntime.WorksRequest(runtime:runtime,prompt:drawBody,imageCount:0,template:.styled(.auto))
        precondition(structured.operation == "generate" && structured.schema == CodexDiagram.schema)
        precondition((try? CodexRuntime.response(Data("  ".utf8),template:.blank)) == nil)
        precondition((try? CodexRuntime.response(Data(repeating:65,count:128001),template:.blank)) == nil)
        print("PASS exact raw Codex stdin, Works request, explicit selection, literal JSON and style-free drawing")
        try drawingResponses(runtime)
        try await explainer(runtime)
        try await director(runtime)

        let cli = CodexRuntime(executable:URL(fileURLWithPath:"CodexBuild/Tests/mock-codex").path)
        let catalog = try await cli.catalog()
        precondition(catalog.models.map(\.model) == ["vision","text"])
        let vision = catalog.models[0], text = catalog.models[1]
        precondition(vision.isDefault && vision.supportsImages && vision.id != vision.model)
        precondition(vision.efforts == ["low","high"] && vision.defaultEffort == "low")
        precondition(!text.supportsImages && text.efforts == ["medium"])
        let suite = "CodexTest-"+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set("missing",forKey:"CodexChat.model")
        defaults.set(cli.executable,forKey:"CodexChat.executable")
        let config = CodexConnection(defaults:defaults)
        config.refresh(force:true)
        while config.loading { try await Task.sleep(nanoseconds:30_000_000) }
        precondition(config.selected == vision && config.model.isEmpty && config.notice != nil)
        config.chooseEffort("high")
        precondition(config.runtime.model == vision.model && config.runtime.effort == "high")
        config.select(text.model)
        precondition(config.effort.isEmpty)
        config.select("--unexpected")
        config.chooseEffort("xhigh")
        precondition(config.selected == text && config.effort.isEmpty)
        precondition(config.template == .director)
        defaults.set("auto",forKey:"CodexChat.style")
        precondition(CodexConnection(defaults:defaults).template == .styled(.auto))
        defaults.set("platform",forKey:"CodexChat.style")
        precondition(CodexConnection(defaults:defaults).template == .styled(.platform))
        config.template = .blank
        precondition(CodexConnection(defaults:defaults).template == .blank)
        config.template = .drawing
        precondition(CodexConnection(defaults:defaults).template == .drawing)
        config.template = .blank
        config.direction = "Codex instructions"
        config.backend = .builtin
        precondition(config.models.isEmpty && CodexConnection(defaults:defaults).backend == .builtin)
        defaults.set("/nonexistent/mock.app",forKey:"CodexChat.works.executable")
        defaults.set("sample/vision",forKey:"CodexChat.works.model")
        config.backend = .works
        config.direction = "Works instructions"
        let recovered = CodexConnection(defaults:defaults)
        precondition(recovered.backend == .works && recovered.direction == "Works instructions" && recovered.template == .blank)
        precondition(recovered.runtime.conversationScope == "works/sample")
        precondition(recovered.runtime.conversationScope != cli.conversationScope)
        precondition(recovered.runtime.conversationScope != CodexRuntime(model:"another/vision",backend:.works).conversationScope)
        config.backend = .codex
        precondition(config.model == text.model && config.executable == cli.executable && config.direction == "Codex instructions")
        while config.loading { try await Task.sleep(nanoseconds:30_000_000) }
        precondition(config.selected == text && config.error == nil)
        defaults.removeObject(forKey:"CodexChat.runtime")
        defaults.set(false,forKey:"CodexChat.selected")
        precondition(CodexConnection(defaults:defaults).backend == .builtin)
        defaults.set(true,forKey:"CodexChat.selected")
        precondition(CodexConnection(defaults:defaults).backend == .codex)
        print("PASS legacy settings, per-runtime preferences, provider isolation and catalog invalidation")
        print("PASS paged discovery, hidden/duplicate models, effective model, modalities, efforts and fallback")

        let pixels = CGContext(data:nil,width:3000,height:150,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixels.setFillColor(CGColor(red:0.2,green:0.5,blue:0.7,alpha:1))
        pixels.fill(CGRect(x:0,y:0,width:3000,height:150))
        let original = NSMutableData()
        let output = CGImageDestinationCreateWithData(original,UTType.jpeg.identifier as CFString,1,nil)!
        let metadata = [kCGImagePropertyTIFFDictionary:[kCGImagePropertyTIFFArtist:"private-test-artist"]]
        CGImageDestinationAddImage(output,pixels.makeImage()!,metadata as CFDictionary)
        precondition(CGImageDestinationFinalize(output))
        let photo = dir.appendingPathComponent("private-name.jpg")
        try (original as Data).write(to:photo)
        let attachment = try await CodexImage.Source.file(photo).load()
        let imageSource = CGImageSourceCreateWithData(attachment.png as CFData,nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource,0,nil) as! [CFString:Any]
        precondition(CGImageSourceGetType(imageSource) as String? == UTType.png.identifier)
        precondition(properties[kCGImagePropertyPixelWidth] as? Int == 2048)
        precondition(attachment.png.range(of:Data("private-test-artist".utf8)) == nil)
        precondition((try? CodexImage(data:Data("not an image".utf8),name:"bad")) == nil)
        precondition((try? CodexImage(data:Data(repeating:1,count:CodexImage.byteLimit+1),name:"too big")) == nil)
        let marker = dir.appendingPathComponent("temp")
        try install(#"""
        [ "$1" = exec ]
        n=0
        echo "$PWD" > "\#(marker.path)"
        while [ "$1" != --output-last-message ]; do
            if [ "$1" = --image ]; then
                n=$((n+1))
                shift
                [ "$1" -ef "$PWD/reference-$n.png" ] || exit 13
                test -s "$1" || exit 14
                /usr/bin/file "$1" | grep -q 'PNG image' || exit 15
            fi
            shift
        done
        [ "$n" -eq 2 ]
        msg="$(cat)"
        case "$msg" in *"private-name"*|*"private-test-artist"*) exit 5 ;; esac
        case "$msg" in *'Selected style: mind'*'CUSTOM-DIRECTION'*'2 image(s)'*) ;; *) exit 6 ;; esac
        printf '%s' '{"message":"收到参考图","nodes":[],"edges":[]}' > "$2"
        """#)
        _ = try await runtime.generate(prompt:"识图",history:[],selection:nil,images:[attachment.png,attachment.png],
                                       template:.styled(.mind),direction:"CUSTOM-DIRECTION")
        let path = try String(contentsOf:marker,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        precondition(!files.fileExists(atPath:path))
        do {
            _ = try await runtime.generate(prompt:"too many",history:[],selection:nil,images:Array(repeating:attachment.png,count:6))
            fatalError("Accepted too many images")
        } catch { precondition(error.localizedDescription.contains("图片")) }
        print("PASS attachment validation, PNG conversion, downsampling, metadata stripping, CLI image flags and cleanup")

        for style in CodexStyle.recipes {
            let draft = style.exampleDiagram
            let roundtrip = try CodexDiagram.decode(JSONEncoder().encode(draft))
            let skeletons = roundtrip.skeletons()
            precondition(JSONSerialization.isValidJSONObject(skeletons))
            if style.isTriptych {
                precondition(style.briefs.count == 3 && style.briefs.first?.content == style.example)
                precondition(Set(style.briefs.map(\.title)).count == 3)
                precondition(draft.groups?.count == 3 && (16...20).contains(draft.nodes.count))
                precondition(Set(draft.nodes.map(\.column)) == Set(0...3))
                precondition(style.prompt(for:"测试主题").contains("测试主题"))
                precondition(!style.prompt(for:"").contains(style.example))
                precondition(style.instructions.contains("FOUR grid columns"))
                let blocks = skeletons.filter { $0["id"] != nil }
                let glyphs = skeletons.filter { $0["type"] as? String == "line" }
                precondition(!glyphs.isEmpty && glyphs.allSatisfy { $0["groupIds"] != nil })
                for (i,b) in blocks.enumerated() {
                    let x = b["x"] as! Int, y = b["y"] as! Int
                    let w = b["width"] as! Int, h = b["height"] as! Int
                    let area = CGRect(x:x,y:y,width:w,height:h)
                    for other in blocks.dropFirst(i+1) {
                        let r = CGRect(x:other["x"] as! Int,y:other["y"] as! Int,
                                       width:other["width"] as! Int,height:other["height"] as! Int)
                        precondition(!area.intersects(r))
                    }
                    let labels = skeletons.filter {
                        ($0["groupIds"] as? [String]) == (b["groupIds"] as? [String]) && $0["type"] as? String == "text"
                    }
                    precondition(labels.count >= 2)
                    for text in labels {
                        let top = text["y"] as! Int, size = text["fontSize"] as! Int
                        let lines = (text["text"] as! String).split(separator:"\n").count
                        precondition(top >= y && top+lines*(size+4) <= y+h)
                    }
                }
                let mono = roundtrip.skeletons(palette:.monochrome)
                for item in mono {
                    for key in ["strokeColor","backgroundColor"] {
                        guard let s = item[key] as? String,s.hasPrefix("#") else { continue }
                        let rgb = Int(s.dropFirst(),radix:16)!
                        precondition(rgb >> 16 == rgb & 255 && rgb >> 8 & 255 == rgb & 255)
                    }
                }
                // Stress local conversion of unstructured/sparse graphs.
                for count in [1,2,3,5,6,7,9,12,17,23,48] {
                    let nodes = (0..<count).map { i in
                        CodexDiagram.Node(id:"r\(i)",label:"独立模块 \(i)",shape:.rectangle,
                                          color:.blue,column:0,row:0,detail:"Sync · 履约与结算")
                    }
                    let output = CodexDiagram(message:"",nodes:nodes,edges:[]).skeletons(style:style)
                    precondition(output.filter { $0["id"] != nil }.count == count)
                }
            }
            let arrows = skeletons.filter { $0["type"] as? String == "arrow" }
            precondition(arrows.count == draft.edges.count)
            let ids = Set(skeletons.compactMap { $0["id"] as? String })
            precondition(ids.count == draft.nodes.count)
            for arrow in arrows {
                for end in ["start","end"] { precondition(ids.contains((arrow[end] as! [String:String])["id"]!)) }
            }
            for alternative in CodexStyle.recipes {
                let alternate = roundtrip.skeletons(style:alternative)
                precondition(Set(alternate.compactMap { $0["id"] as? String }) == ids)
            }
        }
        let count = CodexStyle.recipes.count
        print("PASS \(count) recipes, dense labels and bounds, monochrome, references and \(count*count) local layout combinations")

        let a = CodexDiagram.Node(id:"1",label:"支付",shape:.diamond,color:.orange,column:0,row:0)
        let b = CodexDiagram.Node(id:"2",label:"发货",shape:.rectangle,color:.green,column:0,row:0)
        let edge = CodexDiagram.Edge(from:"1",to:"2",label:"成功")
        let model = CodexDiagram(message:"",nodes:[a,b],edges:[edge])
        let json = try JSONEncoder().encode(model)
        let diagram = try CodexDiagram.decode(json)
        let shapes = diagram.skeletons()
        precondition(shapes.count==3 && (shapes[1]["y"] as? Int ?? 0)>0)
        precondition(JSONSerialization.isValidJSONObject(shapes))
        let middle = CodexDiagram.Node(id:"m",label:"处理中",shape:.rectangle,color:.gray,column:1,row:1)
        let end = CodexDiagram.Node(id:"2",label:"结束",shape:.ellipse,color:.blue,column:2,row:2)
        let routed = CodexDiagram(message:"",nodes:[a,middle,end],edges:[edge]).skeletons()
        let line = routed.last!["points"] as! [[Int]]
        precondition((3...5).contains(line.count))
        for (point, next) in zip(line,line.dropFirst()) {
            precondition(point[0] == next[0] || point[1] == next[1])
        }
        for bad in [CodexDiagram(message:"",nodes:[a,a],edges:[]),
                    CodexDiagram(message:"",nodes:[a],edges:[edge]),
                    CodexDiagram(message:"",nodes:[a],edges:[.init(from:"1",to:"1",label:"")]),
                    CodexDiagram(message:"",nodes:[a,b],edges:Array(repeating:edge,count:73)),
                    CodexDiagram(message:"",nodes:[a,b],edges:[.init(from:"1",to:"2",label:String(repeating:"x",count:37))]),
                    CodexDiagram(message:"",nodes:[],edges:[])] {
            let data = try JSONEncoder().encode(bad)
            precondition((try? CodexDiagram.decode(data)) == nil)
        }
        precondition((try? CodexDiagram.decode(Data(repeating:0,count:129000))) == nil)
        precondition((try? CodexRuntime(executable:"/no/such/codex").resolve()) == nil)
        precondition((try? CodexRuntime(executable:dir.path).resolve()) == nil)
        print("PASS validation, binding references, overlap handling, output limits")
        for (stderr, label) in [("Not logged in","codex login"), ("429","额度"),
                                ("unexpected argument","版本"), ("model not supported","模型"),
                                ("internal detail","退出码")] {
            try install("echo '\(stderr) private-value' >&2; exit 1")
            do {
                _ = try await runtime.generate(prompt:"error",history:[],selection:nil)
                fatalError("Accepted nonzero exit")
            } catch {
                precondition(error.localizedDescription.contains(label))
                precondition(!error.localizedDescription.contains("private-value"))
            }
        }
        var invalid = runtime
        invalid.model = "--unsafe-option"
        do {
            _ = try await invalid.generate(prompt:"error",history:[],selection:nil)
            fatalError("Accepted invalid model")
        } catch { precondition(error.localizedDescription.contains("模型名称")) }
        print("PASS login, quota, compatibility and model errors, redacted diagnostics")
        try install("exec /bin/sleep 20")
        let job = Task { try await runtime.generate(prompt:"cancel",history:[],selection:nil) }
        try await Task.sleep(nanoseconds:300_000_000)
        job.cancel()
        do { _ = try await job.value; fatalError("Uncancelled job") }
        catch is CancellationError {}
        print("PASS cancellation")
    }
}
