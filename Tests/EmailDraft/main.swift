//
//  Email draft suite: spoken "draft an email…" requests, the model's reply
//  read back into fields, and the address rules checked before Send.
//

import Foundation

var failureCount = 0
var checkCount = 0

func check(_ condition: Bool, _ description: String) {
    checkCount += 1
    if !condition {
        failureCount += 1
        print("FAIL: \(description)")
    }
}

func request(_ transcript: String) -> EmailDraftRequest? {
    EmailDraftRequestParser.request(from: transcript)
}

// MARK: - Recognised requests

check(request("draft an email to sam about moving our meeting to friday")
      == EmailDraftRequest(recipientPhrase: "sam", hasContentToWrite: true, refersToScreen: false, isReply: false),
      "draft to sam about …")
check(request("Draft an email to Sam Chen saying I'll be late.")?.recipientPhrase == "Sam Chen", "two-word name, casing kept")
check(request("write me a quick email to my landlord about the broken heater")?.recipientPhrase == "my landlord", "adjective + possessive recipient")
check(request("hey wisp, can you draft an email")
      == EmailDraftRequest(recipientPhrase: nil, hasContentToWrite: false, refersToScreen: false, isReply: false),
      "bare draft opens blank")
check(request("draft an email to sam")
      == EmailDraftRequest(recipientPhrase: "sam", hasContentToWrite: false, refersToScreen: false, isReply: false),
      "recipient only opens blank to sam")
check(request("write an email to ask my professor for an extension")
      == EmailDraftRequest(recipientPhrase: nil, hasContentToWrite: true, refersToScreen: false, isReply: false),
      "to-purpose is not a recipient")
check(request("compose an email about the team offsite")?.hasContentToWrite == true, "topic without recipient")
check(request("send an email to sam@example.com saying thanks")?.recipientPhrase == "sam@example.com", "address recipient")
check(request("send sam an email about lunch")?.recipientPhrase == "sam", "send X an email")
check(request("email mom saying happy birthday")?.recipientPhrase == "mom", "email as verb with separator")
check(request("email sam")
      == EmailDraftRequest(recipientPhrase: "sam", hasContentToWrite: false, refersToScreen: false, isReply: false),
      "email X alone")
check(request("draft a follow-up email to the recruiter thanking them for the interview")?.recipientPhrase == "the recruiter", "follow-up adjective")
check(request("draft an email to sam on friday's plan")?.recipientPhrase == "sam", "'on' ends the name")

// Screen and reply shapes.
check(request("reply to this email saying i'll be there")
      == EmailDraftRequest(recipientPhrase: nil, hasContentToWrite: true, refersToScreen: true, isReply: true),
      "reply to this email")
check(request("draft a reply to this email")?.isReply == true, "draft a reply")
check(request("write a polite response to this message")?.isReply == true, "response to this message")
check(request("email this page to sam")
      == EmailDraftRequest(recipientPhrase: "sam", hasContentToWrite: true, refersToScreen: true, isReply: false),
      "email this page to sam")
check(request("draft an email to sam summarizing this article")?.refersToScreen == true, "summarizing this → screen")
check(request("draft an email to sam about this weekend")?.refersToScreen == false, "this weekend is not the screen")
check(request("draft an email to sam about what's on my screen")?.refersToScreen == true, "on my screen")

// MARK: - Not email requests

check(request("what's in my email") == nil, "question about email")
check(request("email from sam") == nil, "email as a noun")
check(request("email address for sam") == nil, "email address")
check(request("how do i write an email") == nil, "how-to question")
check(request("write a summary of this email") == nil, "summary of an email")
check(request("send the email") == nil, "send the email is not a new draft")
check(request("email sam the notes from today's meeting") == nil, "no clear name boundary → model")
check(request("emails") == nil, "plural noun")
check(request("text sam saying hi") == nil, "a text is not an email")

// MARK: - Recipient splitting

// MARK: - A reply's address, from the app's own text

let mailWindow = ["Inbox", "From: Robin Vale <robin@example.com>\nSubject: Picnic", "To: Me <me@home.org>", "Cc: Dana <dana.li@school-mail.org>"]
let addressLines = EmailAddressList.lines(holdingAddressesIn: mailWindow + mailWindow, ownAddresses: ["ME@home.org"])
check(addressLines == ["From: Robin Vale <robin@example.com>", "Cc: Dana <dana.li@school-mail.org>"], "keeps the lines with addresses, once, without the user's own")
check(EmailAddressList.address("Robin@Example.com", writtenIn: addressLines) == "robin@example.com", "takes the address as the app has it")
check(EmailAddressList.address("robin@examp1e.com", writtenIn: addressLines) == nil, "refuses a misread address")
check(EmailAddressList.address("obin@example.com", writtenIn: addressLines) == nil, "refuses part of an address")
check(EmailAddressList.address("robin@example.co", writtenIn: addressLines) == nil, "refuses a shortened address")
check(EmailAddressList.address("me@home.org", writtenIn: addressLines) == nil, "refuses the user's own address")
check(EmailAddressList.lines(holdingAddressesIn: ["From a@b.com to me@home.org"], ownAddresses: ["me@home.org"]) == ["From a@b.com to (you)"], "keeps the sender when the user is on the same line")
for cutOff in ["robin@example.co…", "robin@example.co...", "robin@mail.example.c…", "…obin@example.com", "andré.b@example.com", "no address here"] {
    check(EmailAddressList.lines(holdingAddressesIn: [cutOff]).isEmpty, "leaves out: \(cutOff)")
}
for whole in ["Write to robin@example.com.", "'robin@example.com'", "mailto:robin@example.com", "(robin@example.com)"] {
    check(EmailAddressList.address("robin@example.com", writtenIn: [whole]) != nil, "finds it in: \(whole)")
}
let crowded = EmailAddressList.lines(holdingAddressesIn: ["a@b.com " + String(repeating: "x@yy.com ", count: 21) + "last@example.com"])
check(crowded.count == 1 && EmailAddressList.address("last@example.co", writtenIn: crowded) == nil && crowded[0].hasSuffix("x@yy.com"), "cuts a long line between addresses")
check(EmailDraftPrompt.systemPrompt(senderFirstName: nil, isReply: true, offersReplyAddresses: true).contains("Exact addresses"), "asks for the sender when there are addresses")
check(!EmailDraftPrompt.systemPrompt(senderFirstName: nil, isReply: true).contains("To: <"), "asks for no address when there are none")
check(EmailDraftPrompt.userMessage(request: "r", recipientDisplayName: nil, screenText: nil, exactAddressLines: addressLines).contains("robin@example.com"), "shows the model the exact lines")

let bothTexts = EmailDraftPrompt.userMessage(request: "r", recipientDisplayName: nil, screenText: "Subiec*: picn c", exactWindowText: "Subject: Picnic")
check(bothTexts.contains("Subject: Picnic") && bothTexts.contains("may be garbled"), "gives the window's exact text, and says the picture's may be garbled")
check(!EmailDraftPrompt.userMessage(request: "r", recipientDisplayName: nil, screenText: "s").contains("exact"), "says nothing about exact text without any")
check(EmailDraftPrompt.systemPrompt(senderFirstName: nil, isReply: true).contains("Always write the email"), "tells the model to write, not ask")

let (splitName, splitTopic) = EmailDraftRequestParser.splitRecipient(fromTextAfterTo: "sarah jane about the trip")
check(splitName == "sarah jane" && splitTopic == "about the trip", "split name/topic")
let (noName, wholeTopic) = EmailDraftRequestParser.splitRecipient(fromTextAfterTo: "the landlord the heater is broken again")
check(noName == nil && wholeTopic == "the landlord the heater is broken again", "too long a name → no recipient")
check(EmailDraftRequestParser.splitRecipient(fromTextAfterTo: "them about it").recipientPhrase == nil, "them is nobody to look up")

// MARK: - To the user themself

check(request("draft an email to me about lunch")?.isAddressedToUser == true, "draft an email to me")
check(request("draft an email to me about lunch")?.hasContentToWrite == true, "to me about lunch has content")
check(request("send me an email about lunch")?.isAddressedToUser == true, "send me an email")
check(request("email me about the dentist")?.isAddressedToUser == true, "email me about …")
check(request("email myself saying buy milk")?.isAddressedToUser == true, "email myself")
check(request("write me an email to my landlord about the heater")?.recipientPhrase == "my landlord", "write me an email is for me, not to me")
check(request("write me an email about the trip")?.isAddressedToUser == false, "write me an email has no recipient")
check(request("draft an email to sam about lunch")?.isAddressedToUser == false, "sam is not the user")
check(EmailDraftPrompt.userMessage(request: "x", recipientDisplayName: "Anay Parwal", isAddressedToUser: true, screenText: nil).contains("note to self"), "self prompt line")

// MARK: - Model reply parsing

let plainReply = """
Subject: Moving Friday's meeting

Hi Sam,

Could we move Friday's meeting to Monday?

Thanks,
Anay
"""
let parsedPlain = EmailDraftReplyParser.parse(modelReply: plainReply)
check(parsedPlain?.subject == "Moving Friday's meeting", "subject read")
check(parsedPlain?.body.hasPrefix("Hi Sam,") == true && parsedPlain?.body.hasSuffix("Anay") == true, "body read")
check(parsedPlain?.toAddress == nil, "no To")

let preambleReply = """
Here's a draft:
**Subject:** Quick question
Body: Hi,

Are you free?
"""
let parsedPreamble = EmailDraftReplyParser.parse(modelReply: preambleReply)
check(parsedPreamble?.subject == "Quick question", "bold subject after a preamble")
check(parsedPreamble?.body == "Hi,\n\nAre you free?", "Body: label stripped")

let replyWithTo = """
To: Lee Park <lee@example.com>
Cc: boss@example.com
Subject: Re: Dinner
Hi Lee, see you there. [SAY: done]
"""
let parsedReplyWithTo = EmailDraftReplyParser.parse(modelReply: replyWithTo)
check(parsedReplyWithTo?.toAddress == "lee@example.com", "To address read")
check(parsedReplyWithTo?.subject == "Re: Dinner", "Re subject")
check(parsedReplyWithTo?.body == "Hi Lee, see you there.", "Cc ignored, tags stripped")

let spacedReply = EmailDraftReplyParser.parse(modelReply: "To: lee@example.com\n\nSubject: Re: Dinner\n\nHi Lee,\n\nSee you there.")
check(spacedReply?.toAddress == "lee@example.com" && spacedReply?.subject == "Re: Dinner", "blank line between To and Subject")
check(spacedReply?.body == "Hi Lee,\n\nSee you there.", "and the body starts after them")

let fencedReply = "```\nSubject: Hi\n\nHello there\n```"
check(EmailDraftReplyParser.parse(modelReply: fencedReply)?.body == "Hello there", "code fence stripped")
check(EmailDraftReplyParser.parse(modelReply: "No subject, just the body.")?.body == "No subject, just the body.", "no headers → whole body")
check(EmailDraftReplyParser.parse(modelReply: "Subject: Empty\n\n") == nil, "empty body → nil")

// MARK: - Address fields

let mixedList = EmailAddressList.parse("Sam Chen <sam@example.com>, lee@example.org; mailto:pat@example.co.uk")
check(mixedList.addresses == ["sam@example.com", "lee@example.org", "pat@example.co.uk"], "mixed address list")
check(mixedList.invalidEntries.isEmpty, "no invalid entries")
check(EmailAddressList.parse("sam, lee@example.org").invalidEntries == ["sam"], "bare name is invalid")
check(EmailAddressList.fieldEntry(displayName: "Sam Chen", address: "sam@example.com") == "Sam Chen <sam@example.com>", "field entry")
check(EmailAddressList.fieldEntry(displayName: "sam@example.com", address: "sam@example.com") == "sam@example.com", "address-only entry")
check(EmailAddressList.fieldEntry(displayName: "Chen, Sam", address: "s@x.io") == "Chen Sam <s@x.io>", "comma removed from name")

check(EmailAddressList.problemBeforeSending(EmailDraftFields(toField: "", body: "hi")) == "Add who it's to.", "needs a recipient")
check(EmailAddressList.problemBeforeSending(EmailDraftFields(toField: "sam", body: "hi")) == "“sam” isn't an email address.", "invalid recipient named")
check(EmailAddressList.problemBeforeSending(EmailDraftFields(toField: "s@x.io", ccField: "nope", body: "hi")) == "“nope” isn't an email address.", "invalid cc named")
check(EmailAddressList.problemBeforeSending(EmailDraftFields(toField: "s@x.io", body: "  ")) == "The email is empty.", "empty body")
check(EmailAddressList.problemBeforeSending(EmailDraftFields(toField: "s@x.io", body: "hi")) == nil, "ready to send")

// MARK: - Replying in Mail

func mailOutput(own: String = "me@home.org,", _ messages: [[String]]) -> String {
    ([own] + messages.map { $0.joined(separator: "\u{1F}") }).joined(separator: "\u{1E}") + "\n"
}
// What Mail's window shares: the sender's name at most, never the address.
let mailHeader = "\u{FFFC}\nRe: Garden  club picnic\nTo: \u{FFFC}\nSee you there! Ask pat@example.net about parking."
func replyTarget(_ messages: [[String]], window: String = mailHeader) -> MailReplyTarget? {
    MailReplyTarget.pick(fromScriptOutput: mailOutput(messages), windowText: window, ownAddresses: ["Me@Work.com"])
}
let robin = "Robin Vale <robin@example.com>"
let picnic = "Garden club picnic"

check(replyTarget([["Re: \(picnic)", robin, robin, "60"]]) == MailReplyTarget(senderName: "Robin Vale", toField: robin), "the sender of the open message")
check(replyTarget([[picnic, "robin@example.com", "robin@example.com", ""]]) == MailReplyTarget(senderName: nil, toField: "robin@example.com"), "a sender with no name")
check(replyTarget([[picnic, "\"Vale, Robin\" <robin@example.com>", "", "60"]]) == MailReplyTarget(senderName: "Vale, Robin", toField: "Vale Robin <robin@example.com>"), "a comma in the name")
check(replyTarget([[picnic, robin, "missing value", "60"]])?.toField == robin, "no reply-to → the sender")
check(replyTarget([[picnic, robin, "Club <club@example.org>", "60"]]) == MailReplyTarget(senderName: "Robin Vale", toField: "club@example.org"), "answers go where the sender asked, without the sender's name on it")
check(replyTarget([[picnic, robin, "me@work.com", "60"]])?.toField == robin, "a reply-to that is the user's own is ignored")
check(replyTarget([["Other plans", robin, robin, "60"]]) == nil, "a message that isn't showing is refused")
check(replyTarget([["", robin, robin, "60"]]) == nil, "no subject to check → refused")
check(replyTarget([[picnic, robin, robin, "60"], ["Budget", "lee@example.org", "", "5"]], window: mailHeader + "\nBudget") == nil, "two different emails selected → refused")
check(replyTarget([[picnic, robin, robin, "900"], ["RE: Fwd: \(picnic)", "Lee <lee@example.org>", "", "300"], ["Re: \(picnic)", "Me <ME@home.org>", "", "5"]])?.toField == "Lee <lee@example.org>", "a conversation → its newest message from someone else")
check(replyTarget([[picnic, "Me <me@work.com>", "me@work.com", "60"]]) == nil, "never the user's own address")
check(replyTarget([]) == nil && MailReplyTarget.pick(fromScriptOutput: "", windowText: mailHeader, ownAddresses: []) == nil, "nothing open → nobody")

// MARK: - Prompt and links

let systemPrompt = EmailDraftPrompt.systemPrompt(senderFirstName: "Anay", isReply: true, offersReplyAddresses: true)
check(systemPrompt.contains("Sign off with the user's first name: Anay."), "sign-off name")
check(systemPrompt.contains("never guess"), "reply To rule")
check(!EmailDraftPrompt.systemPrompt(senderFirstName: nil, isReply: false).contains("Re:"), "no reply rule for a new email")

let userMessage = EmailDraftPrompt.userMessage(request: "draft an email", recipientDisplayName: "Sam Chen", screenText: String(repeating: "x", count: 5000))
check(userMessage.contains("It is to: Sam Chen"), "recipient named")
check(userMessage.contains("<<<") && userMessage.contains(">>>"), "screen text fenced")
check(!userMessage.contains(String(repeating: "x", count: 4001)), "screen text capped")

let gmailURL = EmailComposeLinks.gmailComposeURL(for: EmailDraftFields(toField: "Sam <sam@example.com>", subject: "Hi & bye", body: "Line 1\nLine 2"))
check(gmailURL?.host == "mail.google.com", "gmail host")
let gmailQuery = URLComponents(url: gmailURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
check(gmailQuery.first { $0.name == "to" }?.value == "sam@example.com", "gmail to is the bare address")
check(gmailQuery.first { $0.name == "su" }?.value == "Hi & bye", "gmail subject kept")
check(EmailComposeLinks.plainText(for: EmailDraftFields(subject: "S", body: "B")) == "Subject: S\n\nB", "copy text")

print("\(checkCount - failureCount)/\(checkCount) checks passed")
exit(failureCount == 0 ? 0 : 1)
