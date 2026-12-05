package pxbridge

import "github.com/sagernet/sing-box/experimental/libbox"

// NewRemoteOptions sets the actual Go fields together. For URL, gomobile's
// ObjC property setter (setUrl:) and its generated Go setter (setURL:) differ:
// assigning .url from Swift silently leaves the Go command client with no URL.
func NewRemoteOptions(url, secret string) *libbox.RemoteConnectionOptions {
	return &libbox.RemoteConnectionOptions{URL: url, Secret: secret}
}
