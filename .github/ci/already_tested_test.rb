# frozen_string_literal: true

require_relative "already_tested"

pr = {
  "number" => 12, "merged_at" => "today", "merge_commit_sha" => "merge",
  "base" => { "ref" => "main" },
  "head" => { "repo" => { "full_name" => "org/app" }, "ref" => "topic", "sha" => "head" }
}
run = {
  "id" => 42, "event" => "pull_request", "path" => ".github/workflows/ci.yml",
  "head_sha" => "head", "head_branch" => "topic", "head_repository" => { "full_name" => "org/app" },
  "status" => "completed", "conclusion" => "success"
}
replies = {
  "commits/merge/pulls" => [pr],
  "actions/workflows/ci.yml/runs?event=pull_request&head_sha=head&per_page=10" => { "workflow_runs" => [run] },
  "actions/runs/42/artifacts?name=tested-12-files" => { "artifacts" => [{ "name" => "tested-12-files", "expired" => false }] },
  "actions/runs/42/artifacts?name=tested-12-different" => { "artifacts" => [] }
}

check = lambda do |tree = "files"|
  tested_run("org/app", "merge", tree) { |path| replies.fetch(path) }
end

raise "expected matching run" if check.call != 42
raise "different tree" if check.call("different")

record = replies.fetch("actions/runs/42/artifacts?name=tested-12-files")["artifacts"].first
record["expired"] = true
raise "expired record" if check.call
record["expired"] = false

pulls = replies.fetch("commits/merge/pulls")
pulls.clear
raise "direct push" if check.call
pulls.push(pr, pr)
raise "ambiguous merge" if check.call
pulls.pop

[
  [pr, "merged_at", nil], [pr, "merge_commit_sha", "older"],
  [pr["base"], "ref", "other"],
  [pr["head"]["repo"], "full_name", "fork/app"],
  [run, "status", "in_progress"], [run, "conclusion", "failure"],
  [run, "head_sha", "old"], [run, "head_branch", "different"],
  [run, "head_repository", nil], [run, "event", "workflow_dispatch"],
  [run, "path", ".github/workflows/other.yml"]
].each do |object, key, value|
  original = object.fetch(key)
  object[key] = value
  raise "unexpected reuse for #{key}=#{value.inspect}" if check.call

  object[key] = original
end

pr["head"]["ref"] = "main"
run["head_branch"] = "main"
raise "default branch head" if check.call

puts "CI reuse checks passed"
