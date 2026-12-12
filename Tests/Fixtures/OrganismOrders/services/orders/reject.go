package main

import "example.com/desk/packages/subjects"

func reject(nc Publisher, id string) {
    nc.Publish(subjects.SubjectOrderRejected, []byte(id))
}
