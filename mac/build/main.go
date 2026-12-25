// Packs the two Mac programs and the icon into "ClodHopper.app" and zips
// it. Run by Build-Mac.ps1: build <work folder> <read me> <output zip>
package main

import (
	"archive/zip"
	"bytes"
	"encoding/binary"
	"os"
	"path/filepath"
	"time"
)

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

// One program for Apple silicon and Intel ("universal").
func fat(amd, arm []byte) []byte {
	const align = 1 << 14
	up := func(n int) int { return (n + align - 1) / align * align }
	a := up(8 + 40)
	b := up(a + len(amd))
	out := make([]byte, b+len(arm))
	w := func(at int, vs ...uint32) {
		for i, v := range vs {
			binary.BigEndian.PutUint32(out[at+4*i:], v)
		}
	}
	w(0, 0xcafebabe, 2)
	w(8, 0x01000007, 3, uint32(a), uint32(len(amd)), 14)
	w(28, 0x0100000c, 0, uint32(b), uint32(len(arm)), 14)
	copy(out[a:], amd)
	copy(out[b:], arm)
	return out
}

func icns(dir string) []byte {
	var body bytes.Buffer
	for _, i := range [][2]string{{"ic07", "128"}, {"ic08", "256"}, {"ic09", "512"}, {"ic10", "1024"}} {
		png := must(os.ReadFile(filepath.Join(dir, i[1]+".png")))
		body.WriteString(i[0])
		binary.Write(&body, binary.BigEndian, uint32(len(png)+8))
		body.Write(png)
	}
	head := append([]byte("icns"), 0, 0, 0, 0)
	binary.BigEndian.PutUint32(head[4:], uint32(body.Len()+8))
	return append(head, body.Bytes()...)
}

const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleName</key><string>ClodHopper</string>
	<key>CFBundleDisplayName</key><string>ClodHopper</string>
	<key>CFBundleIdentifier</key><string>local.clodhopper</string>
	<key>CFBundleExecutable</key><string>clodhopper</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.6.6</string>
	<key>CFBundleVersion</key><string>16</string>
	<key>LSMinimumSystemVersion</key><string>12.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
</dict></plist>
`

func main() {
	work, readme, dest := os.Args[1], os.Args[2], os.Args[3]
	var buf bytes.Buffer
	z := zip.NewWriter(&buf)
	add := func(name string, data []byte, mode os.FileMode) {
		h := &zip.FileHeader{Name: "ClodHopper for Mac/" + name, Method: zip.Deflate, Modified: time.Now()}
		h.SetMode(mode) // the program must stay marked as one that can run
		must(must(z.CreateHeader(h)).Write(data))
	}
	const app = "ClodHopper.app/Contents/"
	add("Read me first.txt", must(os.ReadFile(readme)), 0o644)
	add(app+"Info.plist", []byte(plist), 0o644)
	add(app+"PkgInfo", []byte("APPL????"), 0o644)
	add(app+"MacOS/clodhopper", fat(must(os.ReadFile(filepath.Join(work, "amd64"))), must(os.ReadFile(filepath.Join(work, "arm64")))), 0o755)
	add(app+"Resources/AppIcon.icns", icns(work), 0o644)
	add(app+"Resources/Hanken Grotesk licence.txt", must(os.ReadFile("fonts/OFL.txt")), 0o644)
	if err := z.Close(); err != nil {
		panic(err)
	}
	if err := os.WriteFile(dest, buf.Bytes(), 0o644); err != nil {
		panic(err)
	}
}
