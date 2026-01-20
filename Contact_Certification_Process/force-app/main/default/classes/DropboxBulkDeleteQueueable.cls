public class DropboxBulkDeleteQueueable implements Queueable, Database.AllowsCallouts {
    
    private List<String> filePathsToDelete;
    public Map<Id,Contact> ContactRecordsMap;
    
    public DropboxBulkDeleteQueueable(List<String> filePathsToDelete, Map<Id,Contact> contactRecordsMap) {
        this.filePathsToDelete = filePathsToDelete;
        this.ContactRecordsMap = contactRecordsMap;
    }
    
    public void execute(QueueableContext context) {
        if(filePathsToDelete == null || filePathsToDelete.isEmpty()) return;
        
        HttpResponse res;
        
        String token = DropboxFileuploadQueueable.getNewAccessToken();
        
        // 1. Prepare batch delete request
        List<Map<String, Object>> entries = new List<Map<String, Object>>();
        for(String fileName : filePathsToDelete) {
            String fullPath = '/certificates/' + fileName;
            entries.add(new Map<String, Object>{
                'path' => fullPath
            });
        }
        
        // 2. Make single API call to delete all files
        HttpRequest req = new HttpRequest();
        req.setEndpoint('https://api.dropboxapi.com/2/files/delete_batch');
        req.setMethod('POST');
        req.setHeader('Authorization', 'Bearer ' + token);
        req.setHeader('Content-Type', 'application/json');
        req.setBody(JSON.serialize(new Map<String, Object>{
            'entries' => entries
        }));
        
        try {
            res = new Http().send(req);
            System.debug('Bulk delete response: ' + res.getStatusCode() + ' ' + res.getBody());
            
            if(res.getStatusCode() == 200) {
                updateContactRecords();
            }
            
        } catch(Exception e) {
            System.debug('Error in bulk delete: ' + e.getMessage());
            ErrorHandler.logError('DropboxBulkDeleteQueueable','execute',req.getBody(),res.getBody(),e);
        }
    }
    
    private void updateContactRecords() {
        List<Messaging.SingleEmailMessage> emails = new List<Messaging.SingleEmailMessage>();
        List<Contact> contactsToUpdate = new List<Contact>();
        for(String fileName : filePathsToDelete) {
            
           ID recordId = Id.valueOf(fileName.removeEnd('.pdf').substringAfterLast('_'));
            
               contactsToUpdate.add(new Contact(
                Id = recordId,
                DropBox_Id__c = null,
                Status__c = 'Inactive'
            ));
            
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new String[]{ContactRecordsMap.get(recordId).email});
            mail.setSubject('Contact marked Inactive');
            
            
            String emailBody = 'Hello ' + ContactRecordsMap.get(recordId).name + ',\n\n';
            emailBody += 'Your contact has been marked Inactive and certificate is removed from dropbox. \n\nBest,\n Support Team';
            
            mail.setPlainTextBody(emailBody);
            emails.add(mail);
        }
        
        try {
            update contactsToUpdate;
            System.debug('Updated ' + contactsToUpdate.size() + ' contact records');
        } catch(Exception e) {
            ErrorHandler.logError('DropboxBulkDeleteQueueable','updateContactRecords',null,null,e);
        }
        
        try {
            Messaging.sendEmail(emails);
            System.debug('Sent ' + emails.size() + ' emails');
        } catch(Exception e) {
            ErrorHandler.logError('DropboxBulkDeleteQueueable','updateContactRecords',null,null,e);
        }
        
    }
}