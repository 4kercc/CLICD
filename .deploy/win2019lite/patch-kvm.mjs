import { readFileSync, writeFileSync } from "node:fs";

const path = "backend/internal/kvm/kvm.go";
let s = readFileSync(path, "utf8");
const crlf = (text) => text.replace(/\r?\n/g, "\r\n");

const replaceOnce = (label, from, to) => {
  const f = crlf(from);
  const t = crlf(to);
  const count = s.split(f).length - 1;
  if (count !== 1) throw new Error(`${label}: expected 1 occurrence, found ${count}`);
  s = s.split(f).join(t);
};

replaceOnce(
  "generator signature",
  "func windowsAutounattendXML(hostname, adminPassword string, windows11 bool) string {",
  "func windowsAutounattendXML(hostname, adminPassword string, profile windowsInstallProfile) string {"
);

replaceOnce(
  "bypass condition",
  "\tif windows11 {\n\t\tcompatibilityCommands = `",
  "\tif profile.RequiresBypass {\n\t\tcompatibilityCommands = `"
);

replaceOnce(
  "build into variable",
  '\treturn fmt.Sprintf(`<?xml version="1.0" encoding="utf-8"?>\n<unattend xmlns="urn:schemas-microsoft-com:unattend">',
  '\txml := fmt.Sprintf(`<?xml version="1.0" encoding="utf-8"?>\n<unattend xmlns="urn:schemas-microsoft-com:unattend">'
);

replaceOnce(
  "tail post-processing",
  "`, compatibilityCommands, xmlEscape(hostname), xmlEscape(adminPassword), xmlEscape(adminPassword), xmlEscape(setupCommand))\n}",
  "`, compatibilityCommands, xmlEscape(hostname), xmlEscape(adminPassword), xmlEscape(adminPassword), xmlEscape(setupCommand))\n\n" +
    "\t// The template is written for en-US / index 1 / no product key because that is\n" +
    "\t// what an English single-edition ISO needs. Adapt it to the media we actually\n" +
    "\t// have: a language the image lacks makes msoobe crash, index 1 is Server Core\n" +
    "\t// on Server media, and multi-edition media refuse to install without a key.\n" +
    '\tif language := strings.TrimSpace(profile.Language); language != "" && !strings.EqualFold(language, "en-US") {\n' +
    '\t\txml = strings.ReplaceAll(xml, ">en-US<", ">"+xmlEscape(language)+"<")\n' +
    "\t}\n" +
    '\tif index := profile.Index; index > 1 {\n' +
    '\t\txml = strings.Replace(xml, "<Value>1</Value>", fmt.Sprintf("<Value>%d</Value>", index), 1)\n' +
    "\t}\n" +
    '\tif key := strings.TrimSpace(profile.ProductKey); key != "" {\n' +
    '\t\tproductKey := "<ProductKey><Key>" + xmlEscape(key) + "</Key><WillShowUI>Never</WillShowUI></ProductKey>"\n' +
    '\t\txml = strings.Replace(xml, "<Organization>CLICD</Organization>", "<Organization>CLICD</Organization>"+productKey, 1)\n' +
    "\t}\n" +
    "\treturn xml\n}"
);

replaceOnce(
  "createWindowsUnattendISO signature",
  "func createWindowsUnattendISO(target, hostname, adminPassword, mac string, ipv6s []string, ipv4s []string, windows11 bool, initScript string) error {",
  "func createWindowsUnattendISO(target, hostname, adminPassword, mac string, ipv6s []string, ipv4s []string, profile windowsInstallProfile, initScript string) error {"
);

replaceOnce(
  "createWindowsUnattendISO call",
  "windowsAutounattendXML(hostname, adminPassword, windows11)",
  "windowsAutounattendXML(hostname, adminPassword, profile)"
);

replaceOnce(
  "create call site",
  "\t\tif err := createWindowsUnattendISO(unattendPath, cfg.Name, winAdminPassword, mac, ipv6List, ipv4List, IsWindows11Image(image.ID), cfg.InitScript); err != nil {",
  "\t\t// Match the answer file to the media instead of guessing: edition index,\n" +
    "\t\t// UI language and product key all come from the ISO itself.\n" +
    "\t\twindowsProfile := windowsInstallProfileFor(ImagePath(image.ID))\n" +
    "\t\tif IsWindows11Image(image.ID) {\n" +
    "\t\t\twindowsProfile.RequiresBypass = true\n" +
    "\t\t}\n" +
    "\t\tif err := createWindowsUnattendISO(unattendPath, cfg.Name, winAdminPassword, mac, ipv6List, ipv4List, windowsProfile, cfg.InitScript); err != nil {"
);

writeFileSync(path, s);
console.log("kvm.go patched");
