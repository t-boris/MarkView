import sqlite3
INSERT_ORDER = "INSERT INTO orders (product, quantity, total) VALUES (?, ?, ?)"

class OrderRepository:
    def __init__(self, connection: sqlite3.Connection):
        self.connection = connection

    def save(self, product, quantity, total):
        cursor = self.connection.execute(
            INSERT_ORDER,
            (product, quantity, total),
        )
        self.connection.commit()
        return cursor.lastrowid
