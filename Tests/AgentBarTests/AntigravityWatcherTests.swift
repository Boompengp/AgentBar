import Foundation
import Testing
@testable import AgentBar

/// Background commands and subagents in Antigravity's append-only transcript keep
/// the session working across intermediate model replies until completion arrives.
@Suite struct AntigravityWatcherTests {
    @Test func runningBackgroundTaskStaysActiveAcrossYieldReply() {
        let entries: [[String: Any]] = [
            [
                "source": "MODEL",
                "type": "GENERIC",
                "status": "RUNNING",
                "content": "Created At: 2026-12-19T00:21:10+08:00\nTool is running as a background task with task id: conv-1/task-60\nTask Description: xcodebuild test",
            ],
            [
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "content": "Tests are running in the background.",
            ],
        ]
        #expect(AntigravityWatcher.activeBackgroundTasks(in: entries) == ["conv-1/task-60"])
        #expect(AntigravityWatcher.isFinalResponse(entries.last))
    }

    @Test func stillRunningNotificationDoesNotClearActiveTask() {
        let entries: [[String: Any]] = [
            [
                "source": "MODEL",
                "type": "GENERIC",
                "status": "RUNNING",
                "content": "Tool is running as a background task with task id: conv-1/task-60",
            ],
            [
                "source": "SYSTEM",
                "type": "SYSTEM_MESSAGE",
                "status": "DONE",
                "content": "sender=conv-1/task-60 Task id \"conv-1/task-60\" is still running after 60s.",
            ],
        ]
        #expect(AntigravityWatcher.activeBackgroundTasks(in: entries) == ["conv-1/task-60"])
    }

    @Test func finishedSystemMessageClearsActiveTask() {
        let entries: [[String: Any]] = [
            [
                "source": "MODEL",
                "type": "GENERIC",
                "status": "RUNNING",
                "content": "Tool is running as a background task with task id: conv-1/task-60",
            ],
            [
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "content": "Waiting for tests...",
            ],
            [
                "source": "SYSTEM",
                "type": "SYSTEM_MESSAGE",
                "status": "DONE",
                "content": "[Message] sender=conv-1/task-60 content=Task id \"conv-1/task-60\" finished with result:\nCommand exited with code 0.",
            ],
            [
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "content": "All tests passed.",
            ],
        ]
        #expect(AntigravityWatcher.activeBackgroundTasks(in: entries).isEmpty)
        #expect(AntigravityWatcher.isFinalResponse(entries.last))
    }

    @Test func multipleTasksStayActiveUntilAllComplete() {
        let entries: [[String: Any]] = [
            [
                "source": "MODEL",
                "type": "GENERIC",
                "status": "RUNNING",
                "content": "Tool is running as a background task with task id: conv-1/task-1",
            ],
            [
                "source": "MODEL",
                "type": "GENERIC",
                "status": "RUNNING",
                "content": "Tool is running as a background task with task id: conv-1/task-2",
            ],
            [
                "source": "SYSTEM",
                "type": "SYSTEM_MESSAGE",
                "status": "DONE",
                "content": "Task id \"conv-1/task-1\" finished with result: ok",
            ],
        ]
        #expect(AntigravityWatcher.activeBackgroundTasks(in: entries) == ["conv-1/task-2"])

        let afterKill = entries + [[
            "source": "MODEL",
            "type": "GENERIC",
            "status": "DONE",
            "content": "Killed background task conv-1/task-2.",
        ]]
        #expect(AntigravityWatcher.activeBackgroundTasks(in: afterKill).isEmpty)
    }
}
