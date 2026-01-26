public class DropboxBulkDeleteQueueable implements Queueable, Database.AllowsCallouts {
    
    private List<String> fileNamesToDelete;
    public Map<Id, Contact> ContactRecordsMap;
    
    public DropboxBulkDeleteQueueable(List<String> fileNamesToDelete, Map<Id, Contact> contactRecordsMap) {
        this.fileNamesToDelete = fileNamesToDelete;
        this.ContactRecordsMap = contactRecordsMap;
    }
    
    public void execute(QueueableContext context) {
        if(fileNamesToDelete == null || fileNamesToDelete.isEmpty()) return;
        
        // 1. Prepare batch delete request
        List<Map<String, Object>> entries = new List<Map<String, Object>>();
        
        for(String fileName : fileNamesToDelete) {
            try {
                Id contactId = Id.valueOf(fileName.removeEnd('.pdf').substringAfterLast('_'));
                Contact con = ContactRecordsMap.get(contactId);
                
                String fullPath;
                
                if(con != null && con.Account != null && con.Account.Name != null) {
                    String cleanAccountName = con.Account.Name.replace(' ', '_')
                        .replaceAll('[^a-zA-Z0-9_-]', '');
                    fullPath = '/certificates/' + cleanAccountName + '/' + fileName;
                } else {
                    fullPath = '/certificates/' + fileName;
                }
                
                entries.add(new Map<String, Object>{
                    'path' => fullPath
                });
                
            } catch(Exception e) {
                System.debug('ERROR: ' + e.getMessage());
                // Continue with other files
            }
        }
        
        if(entries.isEmpty()) return;
        
        // 2. Make API call to delete files
        try {
            HttpRequest req = new HttpRequest();
            req.setEndpoint('Callout:Dropbox_API/files/delete_batch');
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            
            Map<String, Object> requestBody = new Map<String, Object>{
                'entries' => entries
            };
            
            req.setBody(JSON.serialize(requestBody));
            
            HttpResponse res = new Http().send(req);
            
            System.debug('Delete response: ' + res.getStatusCode());
            
            if(res.getStatusCode() == 200) {
                // 3. Update contact records if deletion was successful
                updateContactRecords();
            } else {
                System.debug('Delete failed: ' + res.getBody());
            }
            
        } catch(Exception e) {
            System.debug('API Error: ' + e.getMessage());
        }
    }
    
    private void updateContactRecords() {
        List<Contact> contactsToUpdate = new List<Contact>();
        
        for(String fileName : fileNamesToDelete) {
            try {
                Id recordId = Id.valueOf(fileName.removeEnd('.pdf').substringAfterLast('_'));
                contactsToUpdate.add(new Contact(
                    Id = recordId,
                    DropBox_Id__c = null,
                    Status__c = 'Inactive'
                ));
            } catch(Exception e) {
                System.debug('Error processing ' + fileName + ': ' + e.getMessage());
            }
        }
        
        if(!contactsToUpdate.isEmpty()) {
            try {
                update contactsToUpdate;
                System.debug('Updated ' + contactsToUpdate.size() + ' contacts');
            } catch(Exception e) {
                System.debug('Update failed: ' + e.getMessage());
            }
        }
    }
}