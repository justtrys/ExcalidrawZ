import Foundation

@main
enum RuntimeTests {
    static func main() async throws {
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
        precondition(line.count == 5)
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
