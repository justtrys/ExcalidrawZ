import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
enum RuntimeTests {
    @MainActor
    static func main() async throws {
        setbuf(stdout,nil)
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? files.removeItem(at:dir) }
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
        config.useCodex = false
        precondition(config.models.isEmpty && !CodexConnection(defaults:defaults).useCodex)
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
                                       style:.mind,direction:"CUSTOM-DIRECTION")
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
        print("PASS all six recipes, labels, references and 36 local layout combinations")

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
